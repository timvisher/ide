import datetime
import json
import os
import pathlib
import re
import shlex
import shutil
import unicodedata

from timvisher.gh import state as state_db
from timvisher.gh.errors import fail

NAME_BYTES = 255
SLUG_CHARS = 60

FILES = {"pr": "pr.md", "issue": "issue.md", "comment": "comment.md", "thread": "root-comment.md",
         "review": "review.md"}


def stamp(created_at):
    when = datetime.datetime.fromisoformat(created_at).astimezone(datetime.timezone.utc)
    return when.strftime("%Y-%m-%dT%H-%M-%S%z")


def author(login):
    return re.sub(r"-+", "-", re.sub(r"[^A-Za-z0-9-]", "-", login or "")).strip("-")


def _clean(text):
    spaced = "".join(" " if unicodedata.category(c) == "Cc" or c == "/" else c for c in text or "")
    collapsed = re.sub(r"\s+", " ", spaced)
    return re.sub(r"[ .]+$", "", re.sub(r"^[ .-]+", "", collapsed))


def slug(text):
    return _clean(_clean(text)[:SLUG_CHARS])


def path_slug(path):
    return slug((path or "").replace("/", "-"))


def _name(head, cut, tail=()):
    def join(middle):
        return "-".join(part for part in (*head, middle, *tail) if part)

    while cut and NAME_BYTES < len(join(cut).encode("utf-8")):
        cut = _clean(cut[:-1])
    return join(cut)


def comment_name(created_at, login, body):
    return _name((stamp(created_at), author(login)), slug(body))


def thread_name(created_at, login, path, line):
    return _name((stamp(created_at), author(login)), path_slug(path), (f"L{line}",))


def review_name(created_at, login):
    return _name((stamp(created_at), author(login)), "", ("review",))


def pr_key(owner, repo, number):
    return f"github.com/{owner}/{repo}/pull/{number}"


def issue_key(owner, repo, number):
    return f"github.com/{owner}/{repo}/issues/{number}"


def child_key(parent_key, group, name):
    return f"{parent_key}/{group}/{name}"


# Two objects can share a name (same second, author and text); the later
# one gets -2, -3, ... rather than a hash, so names stay readable.
def unique(root, key, taken=()):
    candidate, n = key, 2
    while (root / candidate).exists() or candidate in taken:
        candidate = f"{key}-{n}"
        n += 1
    return candidate


def root():
    return state_db.root()


def _row(db, object_id):
    row = db.execute("SELECT id, kind, url, owner, repo, number, database_id, parent_id, store_path, deleted_at "
                     "FROM objects WHERE id = ?", (object_id,)).fetchone()
    if row is None:
        raise KeyError(object_id)
    return dict(zip(("id", "kind", "url", "owner", "repo", "number", "database_id", "parent_id", "store_path",
                     "deleted_at"), row))


def live(db, url):
    row = db.execute("SELECT id, kind, database_id, raw.payload FROM objects LEFT JOIN raw ON raw.object_id = id "
                     "WHERE url = ? COLLATE NOCASE AND deleted_at IS NULL AND store_path NOT LIKE 'archive/%'",
                     (url,)).fetchone()
    if row is None:
        return None
    object_id, kind, database_id, payload = row
    raw = json.loads(payload) if payload else {}
    return {"id": object_id, "kind": kind, "database_id": database_id, "raw": raw.get("root") or raw}


def register(db, *, id, kind, url, owner, repo, store_path, number=None, database_id=None, parent_id=None):
    db.execute("INSERT INTO objects (id, kind, url, owner, repo, number, database_id, parent_id, store_path) "
               "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET url = excluded.url",
               (id, kind, url, owner, repo, number, database_id, parent_id, store_path))


def set_base(db, object_id, name, value, at):
    db.execute("INSERT INTO fields (object_id, name, base, base_at) VALUES (?, ?, ?, ?) "
               "ON CONFLICT (object_id, name) DO UPDATE SET base = excluded.base, base_at = excluded.base_at",
               (object_id, name, json.dumps(value), at))


def set_remote(db, object_id, name, value, at):
    db.execute("INSERT INTO fields (object_id, name, remote, remote_at) VALUES (?, ?, ?, ?) "
               "ON CONFLICT (object_id, name) DO UPDATE SET remote = excluded.remote, remote_at = excluded.remote_at",
               (object_id, name, json.dumps(value), at))


def bases(db, object_id):
    return {name: json.loads(base) for name, base in
            db.execute("SELECT name, base FROM fields WHERE object_id = ? AND base IS NOT NULL", (object_id,))}


def store_file(db, object_id):
    row = _row(db, object_id)
    return root() / row["store_path"] / FILES[row["kind"]]


def source_text(kind, values):
    if kind in ("pr", "issue"):
        body = values.get("body") or ""
        return f"{values.get('title') or ''}\n\n{body}\n" if body else f"{values.get('title') or ''}\n"
    return f"{values.get('body') or ''}\n"


def _write_atomic(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.tmp")
    tmp.write_text(text, encoding="utf-8")
    os.replace(tmp, path)


def _write_bytes_atomic(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def _link(link, target):
    link.parent.mkdir(parents=True, exist_ok=True)
    tmp = link.with_name(f".{link.name}.tmp-link")
    if os.path.lexists(tmp):
        tmp.unlink()
    tmp.symlink_to(target)
    os.replace(tmp, link)


def free(path):
    candidate, n = path, 2
    while os.path.lexists(candidate):
        candidate = path.with_name(f"{path.name}.adopted" + ("" if n == 2 else f"-{n - 1}"))
        n += 1
    return candidate


def merge_move(source, target):
    if not os.path.lexists(target):
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(source, target)
    elif source.is_dir() and not source.is_symlink() and target.is_dir():
        for child in sorted(source.iterdir()):
            merge_move(child, target / child.name)
        source.rmdir()
    else:
        shutil.move(source, free(target))


def promote(db, object_id, source):
    source = pathlib.Path(source).absolute()
    target = place(source, store_file(db, object_id))
    db.execute("DELETE FROM authored WHERE path = ? AND object_id != ?", (str(source), object_id))
    db.execute("INSERT OR IGNORE INTO authored (object_id, path) VALUES (?, ?)", (object_id, str(source)))
    return target


def _same(source, target):
    return source.resolve() == target.resolve() or (
        source.exists() and target.exists() and os.path.samefile(source, target))


def place(source, target):
    source = pathlib.Path(source).absolute()
    if not _same(source, target):
        if target.exists() and target.read_bytes() != source.read_bytes():
            fail("timvisher_gh_store_conflict",
                 f"'{source}' and its store file '{target}' differ, so neither replaces the other.",
                 reason="The store already holds this object's source, from another worktree or an earlier run.",
                 suggestions=[f"Fold what you want from '{source}' into '{target}', then remove '{source}' and rerun",
                              f"Or replace it: 'ln -sf {target} {source}' after copying your text there"])
        if source.is_symlink() and not target.exists():
            _write_bytes_atomic(target, source.read_bytes())
        elif not target.exists():
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(source, target)
        _link(source, target)
    return target


def backfill(db, object_id, fetch=None):
    restored = []
    target = store_file(db, object_id)
    if not target.exists():
        values = bases(db, object_id)
        if not values and fetch is not None:
            values = fetch()
        _write_atomic(target, source_text(_row(db, object_id)["kind"], values))
        restored.append(target)
    check_links(db, object_id)
    for link in _authored(db, object_id):
        if not os.path.exists(link) or not _same(link, target):
            _link(link, target)
            restored.append(link)
    return restored


def _authored(db, object_id):
    return [pathlib.Path(path) for (path,) in
            db.execute("SELECT path FROM authored WHERE object_id = ?", (object_id,)).fetchall()]


# Refused rather than adopted: once the link breaks, a pull can still write
# GitHub's changes into the store file, so neither copy is known to be the
# newer one.
def check_links(db, object_id):
    target = store_file(db, object_id)
    if not target.exists():
        return
    for link in _authored(db, object_id):
        if os.path.exists(link) and not _same(link, target) and link.read_bytes() != target.read_bytes():
            _unlinked(link, target)


def _unlinked(link, target):
    quoted_link, quoted_target = shlex.quote(str(link)), shlex.quote(str(target))
    fail("timvisher_gh_source_unlinked",
         f"'{link}' no longer links to its store file '{target}', and the two differ, so timvisher_gh "
         "publishes neither.",
         reason="timvisher_gh publishes the store file. sed -i and editors' atomic saves replace the symlink "
                "with a regular file, so edits made that way never reach the store.",
         suggestions=[f"Keep the worktree's copy: 'cp {quoted_link} {quoted_target} && "
                      f"ln -sf {quoted_target} {quoted_link}', then rerun",
                      f"Or keep the store's copy: 'ln -sf {quoted_target} {quoted_link}', then rerun",
                      f"To keep the link, edit {quoted_target} itself rather than the link with sed -i or an "
                      "editor's atomic save"])


def archive(db, object_id, now):
    row = _row(db, object_id)
    key = row["store_path"]
    moved = [r[0] for r in db.execute("SELECT id FROM objects WHERE store_path = ? OR store_path LIKE ? ESCAPE '\\'",
                                      (key, key.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"))]
    old, new = root() / key, root() / "archive" / key
    if old.exists():
        merge_move(old, new)
    db.execute("UPDATE objects SET store_path = 'archive/' || store_path "
               f"WHERE id IN ({', '.join('?' * len(moved))})", moved)
    db.execute("UPDATE objects SET deleted_at = ? WHERE id = ?", (now, object_id))
    for moved_id in moved:
        _relink(db, moved_id, store_file(db, moved_id))
    return new


def _relink(db, object_id, target):
    _relink_paths([path for (path,) in db.execute("SELECT path FROM authored WHERE object_id = ?", (object_id,))],
                  target)


def _relink_paths(paths, target):
    for path in paths:
        if pathlib.Path(path).is_symlink():
            _link(pathlib.Path(path), target)


# A thread keeps its node ID when GitHub promotes its first reply to root, so
# the thread object stays and takes over the reply's copy, rather than being
# archived and refetched under a new store path. The deleted root becomes an
# archived comment of the thread under its own roots/ directory, where a later
# archive of the thread can't land on it. The file changes are returned as an
# action to run once the SQL commits, so a fetch that fails later leaves the
# files as they were.
def rehead(db, thread_id, reply_id, database_id, url, now):
    thread = _row(db, thread_id)
    head = root() / thread["store_path"] / FILES["thread"]
    raw = db.execute("SELECT payload FROM raw WHERE object_id = ?", (thread_id,)).fetchone()
    old = (json.loads(raw[0]) if raw else {}).get("root") or {}
    old_paths = [p for (p,) in db.execute("SELECT path FROM authored WHERE object_id = ?", (thread_id,))]
    reply_fields = reply_paths = []
    reply = directory = reply_archive = None
    if reply_id is not None:
        reply = store_file(db, reply_id)
        directory = reply.parent
        reply_archive = root() / "archive" / _row(db, reply_id)["store_path"]
        reply_fields = db.execute("SELECT name, base, base_at, remote, remote_at FROM fields WHERE object_id = ?",
                                  (reply_id,)).fetchall()
        reply_paths = [p for (p,) in db.execute("SELECT path FROM authored WHERE object_id = ?", (reply_id,))]
        db.execute("DELETE FROM fields WHERE object_id = ?", (reply_id,))
        db.execute("DELETE FROM authored WHERE object_id = ?", (reply_id,))
        db.execute("DELETE FROM raw WHERE object_id = ?", (reply_id,))
        db.execute("DELETE FROM objects WHERE id = ?", (reply_id,))
    db.execute("UPDATE objects SET url = ?, database_id = ? WHERE id = ?", (url, database_id, thread_id))
    # Without the old root's REST payload there's no node ID to key its
    # record by, and a made-up one would pass for GitHub's; its copy is
    # still kept, untracked.
    if old.get("node_id"):
        name = comment_name(old["created_at"], old["user"]["login"], old["body"])
        key = unique(root(), child_key(f"archive/{thread['store_path']}", "roots", name))
        register(db, id=old["node_id"], kind="comment", url=thread["url"], owner=thread["owner"],
                 repo=thread["repo"], database_id=thread["database_id"], parent_id=thread_id, store_path=key)
        db.execute("UPDATE objects SET deleted_at = ? WHERE id = ?", (now, old["node_id"]))
        db.execute("INSERT INTO raw VALUES (?, ?, ?) ON CONFLICT (object_id) DO UPDATE SET "
                   "payload = excluded.payload, fetched_at = excluded.fetched_at", (old["node_id"], json.dumps(old), now))
        db.execute("DELETE FROM fields WHERE object_id = ?", (old["node_id"],))
        db.execute("UPDATE fields SET object_id = ? WHERE object_id = ? AND name IN ('body', 'reactions')",
                   (old["node_id"], thread_id))
        db.execute("UPDATE authored SET object_id = ? WHERE object_id = ?", (old["node_id"], thread_id))
        kept = root() / key / FILES["comment"]
    else:
        db.execute("DELETE FROM authored WHERE object_id = ?", (thread_id,))
        db.execute("DELETE FROM fields WHERE object_id = ? AND name IN ('body', 'reactions')", (thread_id,))
        kept = free(root() / "archive" / thread["store_path"] / "roots" / str(thread["database_id"]) / FILES["comment"])
    db.executemany("INSERT INTO fields (object_id, name, base, base_at, remote, remote_at) VALUES (?, ?, ?, ?, ?, ?)",
                   [(thread_id, *row) for row in reply_fields])
    db.executemany("INSERT OR IGNORE INTO authored (object_id, path) VALUES (?, ?)",
                   [(thread_id, path) for path in reply_paths])

    def apply():
        if head.exists():
            kept.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(head, kept)
        _relink_paths(old_paths, kept)
        if reply is None:
            return
        if reply.exists():
            head.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(reply, head)
        _relink_paths(reply_paths, head)
        for name in ("comment.json", "comment.url"):
            if (directory / name).exists():
                (directory / name).unlink()
        if directory.is_dir():
            if any(directory.iterdir()):
                merge_move(directory, reply_archive)
            else:
                directory.rmdir()

    return apply, old.get("node_id")


def export(db, object_ids, record_for, now):
    for object_id in sorted(object_ids):
        row = _row(db, object_id)
        directory = root() / row["store_path"]
        stem = row["kind"]
        _write_atomic(directory / f"{stem}.json", json.dumps(record_for(object_id), indent=2, ensure_ascii=False) + "\n")
        url_file = directory / f"{stem}.url"
        if url_file.exists() and url_file.read_text(encoding="utf-8").strip() != row["url"]:
            os.replace(url_file, directory / f"{stem}.url.bak.{now}")
        if not url_file.exists() or url_file.read_text(encoding="utf-8").strip() != row["url"]:
            _write_atomic(url_file, row["url"] + "\n")


def exporting(state, record_for, clock):
    state.after_commit = lambda touched: export(state.db, touched, record_for, clock())
