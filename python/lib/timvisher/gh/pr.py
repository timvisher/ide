import json
import os
import pathlib
import re
import subprocess
import sys

from timvisher import aictl, browser
from timvisher.gh import adopt, close, fetch, hooks, nouns, perf, record, state, store, sync, targets
from timvisher.gh.errors import ERROR, fail, usage

VERBS = ("fetch", "pull", "push", "edit")

USAGE = """\
Usage: timvisher_gh [-C <path>] pr [fetch|pull|push|edit] [<target>] [options]
       timvisher_gh [-C <path>] pr info [<target>] [<component>]

  pr [<target>]       sync: pull, then push
  pr fetch            update the state for the PR and its conversation; writes no files
  pr pull             fetch, then write GitHub's changes into the store, for objects
                      whose source is unchanged
  pr push             fetch, then push the branch and the description, creating a
                      draft PR from the source if there is none; with no target, no
                      PR and no source, push only the branch
  pr edit             as push, but an error if the PR doesn't exist
  pr ready            wait for the checks, then mark the PR ready (see 'pr ready --help')
  pr merge            merge the PR and wait for it (see 'pr merge --help')
  pr release          merge, then run the merge post-hooks (see 'pr release --help')
  pr close            close the PR; 'already closed' when it is (see 'pr close --help')
  pr reopen           reopen a closed PR; 'already open' when it is
  pr hooks push post  run the push post-hooks for a branch pushed some other way
                      (see 'pr hooks --help')

Options: --plan, --ours, --theirs, --merge, --open, --draft, --ready-for-review,
         --base <branch>

--draft and --ready-for-review set the PR's draft state and are remembered for
later pushes.

The source is <toplevel>/pr.md: the title on line 1, the body from line 3.
"""

HOOKS_USAGE = """\
Usage: timvisher_gh [-C <path>] pr hooks push post

Run the push post-hooks for the worktree's open PR, as 'pr push' does after
pushing, for a branch pushed some other way, such as from magit. It pushes
nothing. With no open PR for the worktree's branch there is nothing to run.
"""

MARK_READY = ("mutation MarkPullRequestReadyForReview($id: ID!) { markPullRequestReadyForReview(input: "
              "{pullRequestId: $id}) { pullRequest { isDraft } } }")
TO_DRAFT = ("mutation ConvertPullRequestToDraft($id: ID!) { convertPullRequestToDraft(input: "
            "{pullRequestId: $id}) { pullRequest { isDraft } } }")


def parse_source(text):
    lines = text.replace("\r\n", "\n").split("\n")
    return {"title": lines[0], "body": "\n".join(lines[2:]).rstrip("\n")}


def source_state(db, object_id):
    return {name.removeprefix("source."): json.loads(value) for name, value in
            db.execute("SELECT name, base FROM fields WHERE object_id = ? AND name LIKE 'source.%'", (object_id,))}


def set_source_state(db, object_id, values, now):
    for name, value in values.items():
        store.set_base(db, object_id, f"source.{name}", value, now)


class PrAdapter:
    managed = ("title", "body", "draft", "base")

    def __init__(self, opened, fetcher, flags):
        self.state = opened
        self.fetcher = fetcher
        self.flags = flags

    def _row(self, item):
        return self.state.db.execute("SELECT owner, repo, number FROM objects WHERE id = ?",
                                     (item.object_id,)).fetchone()

    def fetch(self, item):
        owner, repo, number = self._row(item)
        self.fetcher.pr(owner, repo, number, conversation=False)
        raw = json.loads(self.state.db.execute("SELECT payload FROM raw WHERE object_id = ?",
                                               (item.object_id,)).fetchone()[0])
        return {"title": raw["title"], "body": raw.get("body") or "", "draft": raw["draft"],
                "base": raw["base"]["ref"]}

    def read_source(self, item):
        db = self.state.db
        path = store.store_file(db, item.object_id)
        store.backfill(db, item.object_id)
        values = parse_source(path.read_text(encoding="utf-8"))
        values.update(source_state(db, item.object_id))
        for name in ("draft", "base"):
            if self.flags.get(name) is not None:
                values[name] = self.flags[name]
        if "draft" not in values or "base" not in values:
            bases = store.bases(db, item.object_id)
            values.setdefault("draft", bases.get("draft"))
            values.setdefault("base", bases.get("base"))
        return values

    def write_source(self, item, values):
        db = self.state.db
        path = store.store_file(db, item.object_id)
        store._write_atomic(path, store.source_text("pr", values))
        set_source_state(db, item.object_id, {n: values[n] for n in ("draft", "base") if n in values},
                         self.fetcher.now)

    def push(self, item, values):
        owner, repo, number = self._row(item)
        spec = f"{owner}/{repo}"
        patch = [arg for name in ("title", "body", "base") if name in values
                 for arg in ("-f", f"{name}={values[name]}")]
        if patch:
            fetch.api(spec, "-X", "PATCH", f"repos/{spec}/pulls/{number}", *patch)
        if "draft" in values:
            fetch.api(spec, "graphql", "-f", f"query={TO_DRAFT if values['draft'] else MARK_READY}",
                      "-f", f"id={item.object_id}")
        set_source_state(self.state.db, item.object_id,
                         {n: values[n] for n in ("draft", "base") if n in values}, self.fetcher.now)


class ConversationAdapter:
    managed = ("body",)

    def __init__(self, opened):
        self.state = opened

    def fetch(self, item):
        remote = self.state.db.execute("SELECT remote FROM fields WHERE object_id = ? AND name = 'body'",
                                       (item.object_id,)).fetchone()
        return {"body": json.loads(remote[0]) if remote and remote[0] is not None else ""}

    def read_source(self, item):
        db = self.state.db
        store.backfill(db, item.object_id)
        return {"body": store.store_file(db, item.object_id).read_text(encoding="utf-8")}

    def write_source(self, item, values):
        store._write_atomic(store.store_file(self.state.db, item.object_id), store.source_text(item.kind, values))

    def push(self, item, values):
        raise NotImplementedError("conversation objects are pushed by the comment and thread nouns")


def _git(*args, cwd):
    return perf.run(["git", *args], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                    text=True).stdout.strip()


def _lookup(target):
    spec = f"{target.owner}/{target.repo}"
    kind = "issues" if target.kind == "issue" else "pulls"
    found = fetch.api(spec, f"repos/{spec}/{kind}/{target.number}")
    return {"id": found["node_id"], "database_id": found.get("id")}


def parse(args):
    verb, target, flags = None, None, {"resolution": None, "plan": False, "open": False, "draft": None,
                                       "base": None}
    rest = list(args)
    if rest and rest[0] in VERBS:
        verb = rest.pop(0)
    while rest:
        arg = rest.pop(0)
        match arg:
            case "-h" | "--help":
                sys.stdout.write(USAGE)
                return None
            case "--plan":
                flags["plan"] = True
            case "--ours" | "--theirs" | "--merge":
                if flags["resolution"]:
                    usage("--ours, --theirs and --merge are mutually exclusive")
                flags["resolution"] = arg[2:]
            case "--open":
                flags["open"] = True
            case "--no-open":
                flags["open"] = False
            case "--draft":
                flags["draft"] = True
            case "--ready-for-review":
                flags["draft"] = False
            case "--base":
                if not rest:
                    usage("--base requires a <branch>")
                flags["base"] = rest.pop(0)
            case _ if arg.startswith("-"):
                usage(f"pr: unknown option '{arg}'", "See 'timvisher_gh pr --help'")
            case _ if target is None:
                target = arg
            case _:
                usage(f"pr: unexpected argument '{arg}'", "See 'timvisher_gh pr --help'")
    return verb or "sync", target, flags


def _is_worktree_pr(context, opened, object_id):
    if context is None:
        return False
    raw = json.loads(opened.db.execute("SELECT payload FROM raw WHERE object_id = ?", (object_id,)).fetchone()[0])
    branch = _git("rev-parse", "--abbrev-ref", "HEAD", cwd=context.toplevel)
    return raw["head"]["ref"] == branch and raw["base"]["repo"]["full_name"].lower() == context.spec.lower()


def _agent():
    return bool(os.environ.get("TIMVISHER_AGENT"))


def _refuse(what, suggestions=()):
    fail("timvisher_gh_agent_refused", f"Agents can't {what}; that's for Tim.",
         suggestions=[*suggestions, "Ask Tim to run it",
                      "Agents can push and sync draft PRs on their own worktree's branch, and move its PR back "
                      "to draft with --draft"])


# The conversion lands before the branch push, so nobody reviews a push to a
# PR that is still ready for review.
def _convert_to_draft(opened, found, object_id, url, now):
    fetch.api(f"{found.owner}/{found.repo}", "graphql", "-f", f"query={TO_DRAFT}", "-f", f"id={object_id}")
    with opened.write() as db:
        set_source_state(db, object_id, {"draft": True}, now)
        fetch.Fetcher(opened, now).pr(found.owner, found.repo, found.number, conversation=False)
    aictl.info(code="timvisher_gh_pr_draft", message=f"Moved {url} back to draft.")
    return json.loads(opened.db.execute("SELECT payload FROM raw WHERE object_id = ?", (object_id,)).fetchone()[0])


def _local_sha(context):
    return _git("rev-parse", "HEAD", cwd=context.toplevel)


def _push_branch(context, flags, grant=None):
    args = ["timvisher_git", "push"]
    if _ours(flags):
        args.append("--ours")
    if flags["plan"]:
        args.append("--plan")
    env = {**os.environ, "TIMVISHER_GIT_PUSH_GRANT": grant} if grant else None
    with perf.phase("push_branch"):
        return perf.run(args, cwd=context.toplevel, env=env).returncode


def _ours(flags):
    return flags["resolution"] == "ours"


def _record_head(opened, object_id, sha):
    with opened.write() as db:
        store.set_base(db, object_id, "head", sha, nouns.now())


# Pre-push hooks gate a push, so they run only when the branch is about to
# move, as #6's do: not when it's already pushed, or behind without --ours.
def _branch_moves(context, flags, grant=None):
    ours = _ours(flags)
    args = ["timvisher_git", "push", "--plan"] + (["--ours"] if ours else [])
    with perf.phase("push_plan"):
        done = perf.run(args, cwd=context.toplevel, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    kind = (done.stdout.split() or [""])[0]
    return kind in ("new", "fast-forward", "same-content") or (
        ours and kind in ("behind", "decision")) or (
        kind == "decision" and (grant or "").endswith(" unmoved"))


def _head(context):
    branch = _git("rev-parse", "--abbrev-ref", "HEAD", cwd=context.toplevel)
    if not branch or branch == "HEAD":
        fail("timvisher_gh_pr_no_branch", "Creating a PR needs a branch, and this worktree's HEAD is detached.",
             suggestions=["Check out the branch the PR is for, then rerun"])
    origin = _git("remote", "get-url", "origin", cwd=context.toplevel)
    origin_owner = (re.sub(r"\.git$", "", origin).replace(":", "/").split("/")[-2]
                    if origin else context.spec.split("/")[0])
    owner = context.spec.split("/")[0]
    return branch, branch if origin_owner.lower() == owner.lower() else f"{origin_owner}:{branch}"


def _create(opened, context, source, flags):
    branch, head = _head(context)
    values = parse_source(pathlib.Path(source).read_text(encoding="utf-8"))
    spec = context.spec
    if flags["plan"]:
        print(f"+ pr      (new on {spec} from {head})  create {'a draft ' if flags['draft'] is not False else ''}"
              f"PR from {source}")
        return 0, None
    gate = hooks.Hooks(repo=spec, worktree=context.toplevel, title=values["title"], open_=flags["open"])
    if not gate.pre("push"):
        return ERROR, None
    local_sha = _local_sha(context)
    rc = _push_branch(context, flags, f"{branch} {local_sha} - new" if _agent() else None)
    if rc != 0:
        return rc, None
    base = flags["base"] or fetch.api(spec, f"repos/{spec}")["default_branch"]
    draft = flags["draft"] is not False
    created = fetch.api(spec, f"repos/{spec}/pulls", "-f", f"title={values['title']}", "-f",
                        f"body={values['body']}", "-f", f"head={head}", "-f", f"base={base}", "-F",
                        f"draft={'true' if draft else 'false'}")
    now = nouns.now()
    fetcher = fetch.Fetcher(opened, now)
    owner, repo = created["html_url"].split("/")[3:5]
    with opened.write() as db:
        pr_id = fetcher.pr(owner, repo, created["number"], conversation=False)
        for name, value in {**values, "draft": draft, "base": base}.items():
            store.set_base(db, pr_id, name, value, now)
        set_source_state(db, pr_id, {"draft": draft, "base": base}, now)
        store.set_base(db, pr_id, "head", local_sha, now)
        store.promote(db, pr_id, source)
        adopt.link_context(db, context.toplevel, pr_id)
        opened.touch(pr_id)
    after = hooks.Hooks(repo=f"{owner}/{repo}", worktree=context.toplevel, pr_url=created["html_url"],
                        title=values["title"], state_dir=store.store_file(opened.db, pr_id).parent,
                        open_=flags["open"])
    return (0 if after.post("push") else ERROR), created["html_url"]


def _conversation_items(opened, pr_id, viewer):
    db = opened.db
    adapter = ConversationAdapter(opened)
    rows = db.execute(
        "SELECT o.id, o.kind, o.url, r.payload FROM objects o JOIN raw r ON r.object_id = o.id "
        "WHERE o.deleted_at IS NULL AND o.store_path NOT LIKE 'archive/%' AND (o.parent_id = ? OR o.parent_id IN "
        "(SELECT id FROM objects WHERE parent_id = ? AND kind = 'thread')) ORDER BY o.database_id",
        (pr_id, pr_id)).fetchall()
    items = []
    for object_id, kind, url, payload in rows:
        raw = json.loads(payload)
        author = (raw.get("root") or raw).get("user", {}).get("login")
        items.append(sync.Item(object_id, kind, url, adapter,
                               mine=kind != "review" and (author or "").lower() == viewer.lower()))
    return items


def _nothing_to_hook(context, why):
    aictl.info(code="timvisher_gh_pr_hooks_none", message=f"{why}, so there are no push hooks to run.",
               reason=f"pr hooks runs only for the open PR of {context.toplevel}'s branch.")
    return 0


def _run_hooks(context, args):
    if args[:1] in (["-h"], ["--help"]):
        sys.stdout.write(HOOKS_USAGE)
        return 0
    if args != ["push", "post"]:
        usage(f"pr hooks: unsupported '{' '.join(args)}'", "Usage: timvisher_gh [-C <path>] pr hooks push post")
    if context is None:
        fail("timvisher_gh_target_none", "pr hooks needs a worktree.",
             suggestions=["Run it in the PR's worktree, or with -C <worktree>"])
    opened = state.open_state()
    try:
        store.exporting(opened, lambda object_id: record.record(opened.db, object_id), nouns.now)
        found = targets.resolve("pr", None, context=context, db=opened.db, browser_fallback=False)
        if found is None or found.kind == "source":
            return _nothing_to_hook(context, f"There's no PR for {context.toplevel}")
        with opened.write():
            object_id = fetch.Fetcher(opened, nouns.now()).pr(found.owner, found.repo, found.number,
                                                              conversation=False)
        raw = json.loads(opened.db.execute("SELECT payload FROM raw WHERE object_id = ?", (object_id,)).fetchone()[0])
        url = raw["html_url"]
        if raw["state"] != "open":
            return _nothing_to_hook(context, f"{url} is {raw['state']}")
        if not _is_worktree_pr(context, opened, object_id):
            return _nothing_to_hook(context, f"{url} isn't for {context.toplevel}'s branch")
        source_file = store.store_file(opened.db, object_id)
        pr_hooks = hooks.Hooks(repo=f"{found.owner}/{found.repo}", worktree=context.toplevel, pr_url=url,
                               title=lambda: parse_source(source_file.read_text(encoding="utf-8"))["title"]
                               if source_file.exists() else raw["title"],
                               state_dir=source_file.parent)
        return 0 if pr_hooks.post("push") else ERROR
    except fetch.NotFound as missing:
        fail("timvisher_gh_not_found", f"GitHub has no such PR ({missing}).",
             suggestions=["Check that your gh account can see the repository"])
    finally:
        opened.close()
    return ERROR


def run(context, args):
    os.environ.pop("TIMVISHER_GIT_PUSH_GRANT", None)
    if _agent() and args[:1] in (["ready"], ["merge"], ["release"]):
        _refuse(f"run 'timvisher_gh pr {args[0]}'")
    # Imported here, not at the top: these modules import this one.
    if args[:1] == ["ready"]:
        from timvisher.gh import ready
        return ready.run(context, args[1:])
    if args[:1] == ["merge"]:
        from timvisher.gh import merge
        return merge.run(context, args[1:])
    if args[:1] == ["release"]:
        from timvisher.gh import merge
        return merge.release(context, args[1:])
    if args[:1] in (["close"], ["reopen"]):
        return close.run("pr", args[0], context, args[1:])
    if args[:1] == ["hooks"]:
        return _run_hooks(context, args[1:])
    parsed = parse(args)
    if parsed is None:
        return 0
    verb, target, flags = parsed
    if _agent() and flags["draft"] is False:
        _refuse("mark a PR ready for review")
    rerun = "timvisher_gh pr" + ("" if verb == "sync" else f" {verb}")
    opened = state.open_state()
    try:
        store.exporting(opened, lambda object_id: record.record(opened.db, object_id), nouns.now)
        if context is not None:
            with perf.phase("adopt"):
                adopt.adopt_root(opened, context.toplevel, _lookup, nouns.now())
                adopt.adopt_directory(opened, context.toplevel, "pr", _lookup, nouns.now())
        # A push never syncs the browser's PR: with nothing else to name one, it
        # pushes the branch alone.
        with perf.phase("resolve"):
            found = targets.resolve("pr", target, context=context, db=opened.db, creating=True,
                                    browser_fallback=verb not in ("push", "sync"))
        if found is None:
            if _agent() and not flags["plan"]:
                _refuse("push a branch that has no draft PR")
            rc = _push_branch(context, flags)
            if rc == 0:
                aictl.info(code="timvisher_gh_pr_none",
                           message=f"There's no PR for {context.toplevel} to update.",
                           suggestions=[f"Write {context.toplevel}/pr.md and rerun '{rerun}' to create one"])
            return rc
        if found.kind == "source":
            if verb == "edit":
                fail("timvisher_gh_pr_missing", f"There's no PR for {found.source} to edit.",
                     suggestions=["Create it with 'timvisher_gh pr push' (or the bare 'timvisher_gh pr')"])
            if verb in ("fetch", "pull"):
                aictl.info(code="timvisher_gh_nothing_to_do",
                           message=f"There's no PR yet for {found.source}, so {verb} has nothing to do.",
                           suggestions=["Create it with 'timvisher_gh pr push'"])
                return 0
            if context is None:
                fail("timvisher_gh_target_none", "Creating a PR needs a worktree.",
                     suggestions=["Run it in the PR's worktree, or with -C <worktree>"])
            rc, url = _create(opened, context, found.source, flags)
            if url:
                print(url)
                if flags["open"]:
                    browser.open_tab(url)
            return rc
        if found.kind not in nouns.ACCEPTS["pr"]:
            usage(f"'{found.url}' names a {found.kind}, so pr can't use it.")
        object_id = nouns._object_id(opened.db, found, "pr")
        now = nouns.now()
        fetcher = fetch.Fetcher(opened, now)
        with opened.write():
            pr_id = fetcher.pr(found.owner, found.repo, found.number, conversation=verb in ("fetch", "pull", "sync"))
        object_id = object_id or pr_id
        url = opened.db.execute("SELECT url FROM objects WHERE id = ?", (object_id,)).fetchone()[0]
        with perf.phase("viewer"):
            viewer = fetcher.viewer(f"{found.owner}/{found.repo}")
        worktree_pr = _is_worktree_pr(context, opened, object_id)
        if worktree_pr and not flags["plan"]:
            with opened.write() as db:
                adopt.link_context(db, context.toplevel, object_id)
        if verb == "fetch":
            print(url)
            return 0
        store.check_links(opened.db, object_id)
        if verb in ("pull", "sync"):
            with perf.phase("pull_conversation"):
                items = _conversation_items(opened, object_id, viewer)
                if items:
                    rc = sync.Engine(opened, "pull", now=now, rerun=rerun, resolution=flags["resolution"],
                                     plan_only=flags["plan"],
                                     ask=sync.prompt if sync.interactive() else None).run(items)
                    if rc not in (0,):
                        return rc
        raw = json.loads(opened.db.execute("SELECT payload FROM raw WHERE object_id = ?", (object_id,)).fetchone()[0])
        pushing = verb in ("push", "sync", "edit") and worktree_pr and not flags["plan"]
        grant = None
        if _agent() and verb in ("push", "sync", "edit") and not flags["plan"]:
            if not worktree_pr:
                _refuse("push or edit a PR that isn't for this worktree's branch")
            if not raw["draft"]:
                if not flags["draft"]:
                    _refuse("push a PR that isn't a draft",
                            [f"Move it back to draft and push with '{rerun} --draft'"])
                raw = _convert_to_draft(opened, found, object_id, url, now)
            if source_state(opened.db, object_id).get("draft") is False:
                _refuse("sync a PR whose source says draft: false")
            recorded = store.bases(opened.db, object_id).get("head")
            head = raw["head"]["sha"]
            grant = f"{raw['head']['ref']} {_local_sha(context)} {head} {'unmoved' if recorded == head else 'moved'}"
        source_file = store.store_file(opened.db, object_id)
        pr_hooks = hooks.Hooks(repo=f"{found.owner}/{found.repo}", worktree=context.toplevel if context else None,
                               pr_url=url, title=lambda: parse_source(source_file.read_text(encoding="utf-8"))["title"]
                               if source_file.exists() else raw["title"],
                               state_dir=store.store_file(opened.db, object_id).parent, open_=flags["open"])
        if pushing and _branch_moves(context, flags, grant) and not pr_hooks.pre("push"):
            return ERROR
        if verb in ("push", "sync", "edit") and worktree_pr:
            rc = _push_branch(context, flags, grant)
            if rc != 0:
                return rc
            if not flags["plan"]:
                _record_head(opened, object_id, _local_sha(context))
        item = sync.Item(object_id, "pr", url, PrAdapter(opened, fetcher, flags),
                         mine=raw["user"]["login"].lower() == viewer.lower())
        with perf.phase("sync_pr"):
            rc = sync.Engine(opened, verb, now=now, rerun=rerun, resolution=flags["resolution"],
                             plan_only=flags["plan"], ask=sync.prompt if sync.interactive() else None).run([item])
        given = {name: flags[name] for name in ("draft", "base") if flags[name] is not None}
        if rc == 0 and not flags["plan"] and given and verb in ("push", "sync", "edit"):
            with opened.write() as db:
                set_source_state(db, object_id, given, now)
        if rc == 0 and not flags["plan"]:
            post_ok = pr_hooks.post("push") if pushing else True
            print(url)
            if flags["open"]:
                browser.open_tab(url)
            rc = rc if post_ok else ERROR
        return rc
    except fetch.NotFound as missing:
        fail("timvisher_gh_not_found", f"GitHub has no such PR ({missing}).",
             suggestions=["Check the URL, and that your gh account can see the repository"])
    finally:
        opened.close()
    return ERROR
