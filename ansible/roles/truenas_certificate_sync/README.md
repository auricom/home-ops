# TrueNAS WebUI certificate sync

Run the sync on `storage` to copy its active WebUI certificate chain and private
key to `storage-remote`. Only the remote WebUI restarts, and only when the
certificate chain differs. Previous certificates remain on the remote NAS.

## Deploy from the Ansible workstation

Check that the source certificate covers `storage-remote.feisar.ovh` and that
`storage` trusts its issuer. Sign in to the 1Password CLI with access to
`op://kubernetes/truenas/STORAGE_REMOTE_TRUENAS_API_KEY`. From the repository root, run

```bash
cd ansible
ansible-playbook playbooks/truenas_certificate_sync.yml
```

The role installs `sync.py` and a root-only `api-key` file on `storage`.
The commands below use the [default installation directory](defaults/main.yml).
Rerun the playbook after rotating the remote API key.

## First sync with a self-signed remote certificate

Skip this section if the remote WebUI already has a trusted certificate.

1. Open a trusted console or verified SSH session **on `storage-remote`**.
   Read the fingerprint of the certificate served by its WebUI.

   ```bash
   openssl s_client -connect 127.0.0.1:443 -servername storage-remote.feisar.ovh </dev/null 2>/dev/null |
     openssl x509 -noout -fingerprint -sha256
   ```

   If the WebUI only listens on a specific address, replace `127.0.0.1` with
   that local address. Copy only the colon-separated hex value after `=`.

2. As **root on `storage`**, replace the placeholder with that fingerprint
   and run the sync once.

   ```bash
   TARGET_SHA256='<paste fingerprint here>' /usr/bin/python3 /mnt/vol1/scripts/certificate-sync/sync.py
   ```

   The script checks the remote certificate against the fingerprint before
   sending credentials. If it reports `Unexpected TLS certificate`, stop and
   verify the target hostname and fingerprint from the remote console.

## Verify and schedule on storage

As root, run the following command after the remote WebUI is available.
If you skipped the fingerprint step, this command also performs the first sync.

```bash
/usr/bin/python3 /mnt/vol1/scripts/certificate-sync/sync.py
```

After a certificate change, wait for the remote WebUI to restart and repeat
the command. Expect `WebUI certificate already current`.

In the `storage` TrueNAS WebUI, add a cron job as `root` with the command above
and schedule `0 3 * * 0` (Sunday at 03:00 in the NAS time zone).
Leave `TARGET_SHA256` out of the job so normal TLS verification applies
after certificate rotation. Ansible leaves scheduling to the operator.
