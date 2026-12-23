# Immich PostgreSQL 18 → 19

Run this from the repository root in fish. Provisioning reconciles both clusters
in `default`. Immich continues to use `immich-db` until the separate hostname
change. Do not mount its PVC or restore its physical backup into PostgreSQL 19.
A logical restore rebuilds indexes with the new libc and VectorChord versions.

## Preflight

After the provisioning change reconciles, check both clusters and the target
Database. Require Ready and ContinuousArchiving, a recent completed backup for
each cluster, and `applied: true` for the database and all seven extensions.
Check free Ceph space, the target's 10 GiB volume and the local dump filesystem.

```fish
kubectl -n default get clusters.postgresql.cnpg.io immich-db immich-pg -o yaml | yq '.items[] | [.metadata.name, .status.conditions]'
kubectl -n default get backups.postgresql.cnpg.io
kubectl -n default get databases.postgresql.cnpg.io immich-pg -o yaml | yq '.status'
set primary (kubectl -n default get clusters.postgresql.cnpg.io immich-pg -o jsonpath='{.status.currentPrimary}')
kubectl -n default exec $primary -c postgres -- df -h /var/lib/postgresql/data
```

Use one terminal per port forward. Reconnect and verify endpoints after any
primary restart. The two clusters use the same credentials.

```fish
kubectl -n default port-forward service/immich-db-rw 15418:5432
```

```fish
kubectl -n default port-forward service/immich-pg-rw 15419:5432
```

In a third, private shell use PostgreSQL 19 clients. Keep the archives outside
Git and the database PVCs. Treat the dumps and inventories as private data.

```fish
pg_dump --version
pg_restore --version
psql --version
set -gx SOURCE_HOST 127.0.0.1
set -gx SOURCE_PORT 15418
set -gx SOURCE_DB immich
set -gx SOURCE_USER immich
set -gx SOURCE_PASSWORD (kubectl -n default get secret immich-db-app -o jsonpath='{.data.password}' | base64 --decode)
set -gx TARGET_HOST 127.0.0.1
set -gx TARGET_PORT 15419
set -gx TARGET_USER immich
set -gx TARGET_PASSWORD "$SOURCE_PASSWORD"
set -gx TARGET_DB immich_rehearsal
set -gx DUMP_DIR (mktemp -d "$HOME/immich-pg19.XXXXXXXX")
set helper ./docs/cnpg-examples/logical-copy.sh
set app kubernetes/apps/default/immich
function immich_target_sql
    PGPASSWORD="$TARGET_PASSWORD" psql -X -v ON_ERROR_STOP=1 -h "$TARGET_HOST" -p "$TARGET_PORT" -U "$TARGET_USER" -d "$TARGET_DB" $argv
end
```

## Rehearse on a disposable database

Clone only the new Database declaration. Its deletion policy applies only to
`immich_rehearsal`. Keep the final database empty.

```fish
yq '.metadata.name = "immich-pg-rehearsal" | .spec.name = "immich_rehearsal" | .spec.databaseReclaimPolicy = "delete"' $app/cnpg/pg19/database.yaml | kubectl -n default create -f -
kubectl -n default get databases.postgresql.cnpg.io immich-pg-rehearsal -o yaml | yq '.status'
```

Wait for all extensions. Verify PostgreSQL 19, preload and mounted paths,
`vector` and `vchord` 1.5.0. Stop on any error or missing extension.

```fish
set checks 'SELECT version(); SHOW shared_preload_libraries; SHOW extension_control_path; SHOW dynamic_library_path; SELECT extname, extversion FROM pg_extension ORDER BY 1;'
immich_target_sql -c "$checks"
set -gx DUMP_FILE "$DUMP_DIR/rehearsal.dump"
time $helper dump
and time $helper restore
and immich_target_sql -c 'ANALYZE'
```

Record timings and run the index checks below. Live source counts may change.
Once satisfied, remove the disposable copy and confirm the final database is
still empty. Deleting this resource drops the rehearsal database.

```fish
kubectl -n default delete databases.postgresql.cnpg.io immich-pg-rehearsal
set -gx TARGET_DB immich
immich_target_sql -c "$checks"
immich_target_sql -c "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'"
```

## Freeze writes

1. Confirm a fresh completed source backup and healthy WAL archiving. To trigger
   a backup, use the function below with `immich-db`. Wait for phase `completed`.
2. In a separate GitOps change remove the zeroscaler component from only the
   `immich` and `immich-microservices` Kustomizations in `ks.yaml`. Set
   `spec.values.controllers.<controller>.replicas` to 0 in both HelmReleases
   and `spec.values.controllers.immich-sync.cronjob.suspend` to true in sync.
3. Wait for Flux and Helm reconciliation. Check that the HPAs are gone, both
   Deployments have zero pods and no sync Job is active. Keep Dragonfly running.
   Check the source as postgres for other sessions. Stop if any writer remains.

```fish
function immich_backup --argument-names cluster
    kubectl -n default get scheduledbackups.postgresql.cnpg.io "$cluster" -o json | jq '{apiVersion,kind:"Backup",metadata:{generateName:(.metadata.name+"-manual-")},spec:(.spec | {cluster,method,pluginConfiguration})}' | kubectl -n default create -f -
end
immich_backup immich-db
kubectl -n default get backups.postgresql.cnpg.io
```

```fish
kubectl -n default get hpa,deploy,pod,cronjob,job | grep immich
set source_primary (kubectl -n default get clusters.postgresql.cnpg.io immich-db -o jsonpath='{.status.currentPrimary}')
kubectl -n default exec $source_primary -c postgres -- psql -X -d immich -c "SELECT pid, usename, application_name, state FROM pg_stat_activity WHERE datname = current_database() AND backend_type = 'client backend' AND pid <> pg_backend_pid()"
```

## Final copy and verification

Use a fresh filename for every attempt. The helper reuses existing archives.
Verify target and source ports and the final database name before restoring.

```fish
set -gx TARGET_DB immich
set -gx DUMP_FILE "$DUMP_DIR/frozen-"(date -u +%Y%m%dT%H%M%SZ)".dump"
test ! -e "$DUMP_FILE"
and $helper inventory > "$DUMP_DIR/source.txt"
and $helper dump
and $helper restore
and immich_target_sql -c 'ANALYZE'
and SOURCE_PORT=$TARGET_PORT SOURCE_DB=$TARGET_DB $helper inventory > "$DUMP_DIR/target.txt"
and diff -u "$DUMP_DIR/source.txt" "$DUMP_DIR/target.txt"
```

Expect differences in versions and size. Require identical user table names,
exact row counts and sequence values. The initial inventory contained 85 tables,
26,405 smart-search embeddings and 25,053 face embeddings. Use the frozen
inventory as the authority. Require no unexpected table owners, no invalid
indexes, and two ready, valid vchordrq indexes.

```fish
immich_target_sql -c "SELECT tablename, tableowner FROM pg_tables WHERE schemaname = 'public' AND tableowner <> 'immich'"
immich_target_sql -c "SELECT indexrelid::regclass, indisvalid, indisready, pg_get_indexdef(indexrelid) FROM pg_index WHERE NOT indisvalid OR NOT indisready OR indexrelid IN ('public.clip_index'::regclass, 'public.face_index'::regclass)"
immich_target_sql -c "SELECT datcollversion, pg_database_collation_actual_version(oid) FROM pg_database WHERE datname = current_database()"
```

Require matching collation versions. If verification fails, keep the old
hostname, resume the original writers and investigate. Do not restore over a
partially populated database. Take a new PG19 backup after the final copy.

```fish
immich_backup immich-pg
kubectl -n default get backups.postgresql.cnpg.io
```

## Cut over and roll back

1. While replicas are still zero, change only `DB_HOSTNAME` in
   `kubernetes/apps/default/immich/app/externalsecret.yaml` to
   `immich-pg-rw.default.svc.cluster.local.` and reconcile through Git.
   Verify the generated Secret before starting either writer.

   ```fish
   kubectl -n default get secret immich-database -o jsonpath='{.data.DB_HOSTNAME}' | base64 --decode
   ```

2. Restore both deployments to one replica, keeping autoscaling and sync paused.
   Check logs, timeline, smart search, faces, uploads and background jobs.
   Revert the remaining freeze changes once healthy.
3. Before any new writes, rollback means restoring
   `immich-db-rw.default.svc.cluster.local.`, verifying the Secret and undoing
   the freeze. Once either PG19 writer starts, assume data may have changed.
   Freeze again and reconcile changes before switching back.
4. Check the post-copy backup completed and WAL continues to archive. Rehearse
   recovery on an isolated PG19 cluster using the same image pair and
   `bootstrap.recovery.source: immich-pg-restore` in place of `bootstrap.initdb`.
   Give it a new name and PVC, keep the external source, omit the archiver
   plugin so it cannot write to the original archive, and verify recovered data.
5. Keep PG18 for at least seven days and until recovery succeeds. Retire its
   resources separately, retaining the shared `immich-db-app` ExternalSecret.
   Close port forwards, exit the private shell and dispose of local archives
   according to the backup policy.

## Future upgrades

Review the [extension image](https://github.com/grzonu/vchord-cnpg) against
[PGSTY releases](https://github.com/pgsty/vchord/releases). Check the upgrade
SQL path and Immich's version range. Renovate groups image and SQL updates
for review. Stage the image change first, wait for the single-instance restart,
then advance the Database version. Check indexes and search after each upgrade.
