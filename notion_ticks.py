"""Optional Notion checkbox sync. Match only by data source and page UUID."""
import json
import os
import sys
import time
from uuid import UUID, uuid4

from focusbar_io import lock, now, read, request, save


def settings():
    cfg = read("config.json", {}).get("notion", {})
    if os.getenv("NOTION_ENABLED", str(cfg.get("enabled", False))).lower() not in ("1", "true"):
        return None

    def option(key, default=""):
        return os.getenv("NOTION_" + key.upper(), cfg.get(key, default))

    source = str(UUID(option("data_source_id")))
    direction = option("direction", "import")
    if direction not in ("import", "two-way") or not option("token"):
        raise ValueError("Check Notion settings")
    return {"source": source, "title": option("title_property", "Name"),
            "done": option("done_property", "Done"), "direction": direction,
            "token": option("token")}


def api(config, path, body, method="POST"):
    headers = {"Authorization": "Bearer " + config["token"],
               "Notion-Version": "2025-09-03", "Content-Type": "application/json"}
    time.sleep(0.35)
    return request("https://api.notion.com/v1/" + path, headers, json.dumps(body).encode(), method)


def query(config):
    pages = {}
    body = {"page_size": 100}
    while True:
        response = api(config, "data_sources/" + config["source"] + "/query", body)
        for page in response["results"]:
            if page.get("object") != "page" or page.get("in_trash") or page.get("archived"):
                continue
            props = page["properties"]
            title = "".join(part["plain_text"] for part in props[config["title"]]["title"]).strip()
            done = props[config["done"]]["checkbox"]
            if title and isinstance(done, bool):
                pages[str(UUID(page["id"]))] = (title, done)
        if not response["has_more"]:
            return pages
        body["start_cursor"] = response["next_cursor"]


def load_tasks():
    tasks = read("tasks.json")
    if not isinstance(tasks, list):
        raise ValueError("Open FocusBar first")
    ids = set()
    for task in tasks:
        uid = UUID(task["id"])
        if uid in ids or not isinstance(task["title"], str) or type(task["done"]) is not bool:
            raise ValueError("Invalid tasks")
        ids.add(uid)
    return tasks


def linked(rows, source):
    links = {}
    for row in rows:
        if str(row.get("notion_source")).lower() == source:
            page = str(UUID(row["notion_id"]))
            if page in links:
                raise ValueError("Duplicate link")
            links[page] = row
    return links


def sync(config, dry_run):
    source = config["source"]
    with lock():
        before = linked(load_tasks(), source)
    pages = query(config)
    if dry_run:
        print(f"Found {len(pages)} tasks. Dry run, no changes.")
        return
    # Push only deliberate edits on previously imported rows still in this source.
    if config["direction"] == "two-way":
        for page, row in before.items():
            if not row.get("pending") or page not in pages or pages[page][1] == row["done"]:
                continue
            with lock():
                if linked(load_tasks(), source).get(page) != row:
                    continue
            api(config, "pages/" + page,
                {"properties": {config["done"]: {"checkbox": row["done"]}}}, "PATCH")
            pages[page] = (pages[page][0], row["done"])

    with lock():
        rows = load_tasks()
        current = linked(rows, source)
        changed = False
        for page, (title, done) in pages.items():
            row = current.get(page)
            if row != before.get(page):
                continue  # Local edit or removal during the network round trip.
            if row is None:
                rows.append(dict(id=str(uuid4()), title=title, done=done, section="quick",
                                 notion_id=page, notion_source=source))
                changed = True
            elif row["done"] != done or row["title"] != title or row.get("pending"):
                row.update(title=title, done=done)
                row.pop("pending", None)
                changed = True
        if changed:
            save("tasks.json", rows)
        save("sync.json", {"status": "ok", "ran": now()})


def main():
    dry_run = os.getenv("DRY_RUN") == "1"
    try:
        config = settings()
        if config:
            with lock(".notion.lock"):
                sync(config, dry_run)
        return 0
    except Exception:
        if not dry_run:
            try:
                save("sync.json", {"status": "failed", "ran": now()})
            except OSError:
                pass
        print("Notion sync failed. Check access, data source, properties and local files.", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
