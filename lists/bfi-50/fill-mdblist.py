#!/usr/bin/env python3
"""Fill an MDBList static list from bfi-50-before-14.json, in watch plan order.

Usage: MDBLIST_API_KEY=... fill-mdblist.py [LIST_ID]
Without LIST_ID, a new public list is created.
"""

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

NAME = "BFI - 50 films to see by age 15"
FILMS = Path(__file__).with_name("bfi-50-before-14.json")


def post(path, body):
    key = urllib.parse.urlencode({"apikey": os.environ["MDBLIST_API_KEY"]})
    request = urllib.request.Request(
        f"https://api.mdblist.com{path}?{key}",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "User-Agent": "fill-mdblist"},
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            result = json.load(response)
    except urllib.error.HTTPError as error:
        sys.exit(f"{path}: HTTP {error.code} {error.read().decode(errors='replace')}")
    print(path, json.dumps(result, ensure_ascii=False))
    return result


if not os.environ.get("MDBLIST_API_KEY"):
    sys.exit("MDBLIST_API_KEY is not set")

ids = [film["imdb_id"] for film in json.loads(FILMS.read_text(encoding="utf-8"))]

if len(sys.argv) > 1:
    list_id = int(sys.argv[1])
else:
    list_id = post("/lists/user/add", {"name": NAME, "private": False})["id"]

post(f"/lists/{list_id}/items/add", {"movies": [{"imdb": i} for i in ids]})
missing = post(
    f"/lists/{list_id}/items/reorder",
    {"items": [{"mediatype": "movie", "ids": {"imdb": i}} for i in ids]},
).get("not_found")

if missing:
    sys.exit(f"{len(missing)} of {len(ids)} films are not on list {list_id}: {missing}")
print(f"{len(ids)} films on list {list_id}")
