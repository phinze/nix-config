"""Turns the web window's page for a rig into data rex-pages.lua can draw.

usage: rex-pages-data OUT page RIG [JSON]   JSON: {"views": {repo index: view}, "have": hash}
       rex-pages-data OUT image RIG HREF    save a page's picture, print its path
       rex-pages-data OUT call METHOD PATH [BODY]

The reply lands in the file OUT, whole or not at all, as {"ok": true, "data": ...}
or {"ok": false, "error": "..."}. A Rex block can't take keys while it waits on a
command, so this goes to the background at once and the block looks for the file.

Recto renders the page and rig answers for comments, both through $RIG_WINDOW
(zz_window.go), so nothing about a diff or an answer is worked out here. This
only reads the markup recto wrote. When recto renames a class, look here.
"""

import hashlib
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from html.parser import HTMLParser
from urllib.parse import quote

VOID = {"br", "img", "hr", "input", "col", "wbr", "source"}
BLOCKS = {
    "p", "div", "ul", "ol", "table", "pre", "blockquote", "figure", "h1", "h2", "h3", "h4", "h5",
    "h6", "details", "summary", "article", "section", "header", "hr", "nav", "footer", "button", "dl",
}


def call(method, path, body=None):
    argv = [os.environ["RIG_WINDOW"], "__window", method, path]
    if body is not None:
        argv.append(body)
    r = subprocess.run(argv, capture_output=True, timeout=60)
    return r.returncode, r.stdout, r.stderr.decode(errors="replace").strip()


def get_json(path):
    code, out, err = call("GET", path)
    if code:
        raise RuntimeError(err or out.decode(errors="replace"))
    return json.loads(out)


class Node:
    __slots__ = ("tag", "at", "kids", "up")

    def __init__(self, tag, at, up):
        self.tag, self.at, self.up, self.kids = tag, at, up, []

    def has(self, cls):
        return cls in self.at.get("class", "").split()

    def walk(self):
        for k in self.kids:
            if isinstance(k, Node):
                yield k
                yield from k.walk()

    def find(self, tag=None, cls=None):
        return next(self.all(tag, cls), None)

    def all(self, tag=None, cls=None):
        return (n for n in self.walk() if (not tag or n.tag == tag) and (not cls or n.has(cls)))

    def nodes(self):
        return [k for k in self.kids if isinstance(k, Node)]

    def text(self):
        return "".join(k if isinstance(k, str) else "\n" if k.tag == "br" else k.text() for k in self.kids)


class Tree(HTMLParser):
    def __init__(self, source):
        super().__init__(convert_charrefs=True)
        self.root = self.at = Node("root", {}, None)
        self.feed(source)
        self.close()

    def handle_starttag(self, tag, attrs):
        # A new row, cell or item ends the one it follows when that was left open.
        n = Node(tag, {k: v if v is not None else "" for k, v in attrs}, self.at)
        self.at.kids.append(n)
        if tag not in VOID:
            self.at = n

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag not in VOID:
            self.at = self.at.up

    def handle_endtag(self, tag):
        n = self.at
        while n.up and n.tag != tag:
            n = n.up
        if n.up:
            self.at = n.up

    def handle_data(self, data):
        self.at.kids.append(data)


def squash(pieces):
    """Collapse whitespace as a browser would, and join pieces that look alike."""
    out, space = [], True
    for text, look, link in pieces:
        text = re.sub(r"\s+", " ", text)
        if space:
            text = text.lstrip(" ")
        if not text:
            continue
        space = text.endswith(" ")
        if out and out[-1][1:] == [look, link]:
            out[-1][0] += text
        else:
            out.append([text, look, link])
    if out:
        out[-1][0] = out[-1][0].rstrip(" ")
        if not out[-1][0]:
            out.pop()
    return out


MARKS = {"strong": "b", "b": "b", "em": "i", "i": "i", "code": "c", "kbd": "c", "del": "s", "s": "s"}
CLASSES = {"dim": "d", "add": "g", "del": "r", "outdated": "y", "landed": "g", "tl-who": "b", "error": "r"}


def inline(node, look="", link=""):
    out = []
    for k in node.kids:
        if isinstance(k, str):
            out.append([k, look, link])
            continue
        if k.tag == "br":
            out.append([" ", look, link])
            continue
        if k.tag == "img":
            out.append(["▣ " + (k.at.get("alt") or "picture"), look, link or "img:" + k.at.get("src", "")])
            continue
        extra = MARKS.get(k.tag, "") + "".join(v for c, v in CLASSES.items() if k.has(c))
        to = k.at.get("href", link) if k.tag == "a" else link
        if k.has("shot"):
            to = "img:" + k.at.get("href", "")
        out += inline(k, "".join(sorted(set(look + extra))), to)
    return out


def plain(pieces):
    return "".join(p[0] for p in pieces)


def number(s):
    s = s.strip()
    return int(s) if s.isdigit() else None


class Page:
    """Flattens one page's markup to a list of items, each with what a comment on it is about."""

    def __init__(self, doc, anchor):
        self.doc, self.anchor, self.items = doc, anchor, []

    def add(self, kind, **x):
        x = {k: v for k, v in x.items() if v not in (None, "", [], False)}
        x["k"] = kind
        if self.anchor:
            x["a"] = self.doc.anchor(self.anchor)
        self.items.append(x)
        return x

    def sub(self, node, **changes):
        """The items inside node, kept apart from this page's."""
        p = Page(self.doc, {**self.anchor, **changes} if self.anchor else None)
        p.blocks(node)
        return p.items

    def blocks(self, node, ind=0):
        run = []

        def flush():
            t = squash(run)
            run.clear()
            if t:
                self.add("p", t=t, ind=ind)

        for k in node.kids:
            if isinstance(k, str) or k.tag not in BLOCKS:
                run += inline(Node_of(k)) if isinstance(k, str) or k.tag in ("br", "img") else wrapped(k)
                continue
            flush()
            self.block(k, ind)
        flush()

    def block(self, n, ind):
        if n.has("tour-label") or n.has("outline") or n.has("brief-strip") or n.tag == "footer":
            return
        if n.tag in ("h1", "h2", "h3", "h4", "h5", "h6"):
            t = squash(inline(n))
            if n.tag in ("h1", "h2") and self.anchor and "what" in self.anchor:
                title = plain(t)
                self.anchor = {**self.anchor, "section": n.at.get("data-mark") or title,
                               "label": self.anchor["what"] + " › " + title}
            link = n.find("a")
            self.add("h", l=int(n.tag[1]), t=t, id=n.at.get("id"), mark=n.at.get("data-mark"),
                     go=link and link.at.get("href", "").startswith("rig:") and link.at["href"])
        elif n.tag == "p":
            self.add("p", t=squash(inline(n, "r" if n.has("error") else "d" if n.has("dim") or n.has("empty") else "")), ind=ind)
        elif n.tag in ("ul", "ol"):
            for i, li in enumerate((x for x in n.nodes() if x.tag == "li"), int(n.at.get("start") or 1)):
                self.item(li, f"{i}. " if n.tag == "ol" else "• ", ind)
        elif n.tag == "hr":
            self.add("rule")
        elif n.tag == "blockquote":
            self.add("bq", items=self.sub(n), ind=ind)
        elif n.tag == "figure" and n.has("quote"):
            self.quote(n)
        elif n.tag == "figure" and n.has("diagram"):
            self.add("diagram", src=n.text())
        elif n.tag == "pre":
            self.add("code", lines=n.text().rstrip("\n").split("\n"))
        elif n.tag == "table" and n.has("diff"):
            self.add("rows", rows=self.rows(n))
        elif n.tag == "table":
            rows = [[squash(inline(c)) for c in r.nodes() if c.tag in ("td", "th")] for r in n.all("tr")]
            self.add("table", rows=rows, head=n.find("th") is not None)
        elif n.has("ask"):
            self.ask(n)
        elif n.has("draft-card"):
            self.draft(n)
        elif n.tag == "article" and n.has("review"):
            pr = n.at.get("data-pr", "")
            repo = (self.anchor or {}).get("repo", "")
            a = {"kind": "review", "repo": repo, "section": pr,
                 "label": (repo + " " if repo else "") + "review summary" + (f" for PR #{pr}" if pr else "")}
            head = n.find(cls="review-head")
            self.add("review", t=squash(inline(head)), items=self.sub(without(n, head), **a, what=None))
        elif n.has("pr-review"):
            pr = n.at.get("data-pr", "")
            repo = (self.anchor or {}).get("repo", "")
            self.items += self.sub(n, kind="review", section=pr, what=None,
                                   label=(repo + " " if repo else "") + f"review summary for PR #{pr}")
        elif n.has("file"):
            self.file(n)
        elif n.has("revs"):
            self.revs(n)
        elif n.has("lensbar"):
            steps = list(n.all("button", "step"))
            x = self.add("lens", t=squash(inline(n.find(cls="crumbs"))),
                     up=[[squash(inline(b)), view_of(b)] for b in n.all("button", "crumb")])
            # An empty view is the whole stack, so it isn't the same as none.
            for key, b in (("older", steps[0]), ("newer", steps[1])):
                if view_of(b) is not None:
                    x[key] = view_of(b)
        elif n.tag == "button":
            if n.has("start-here"):
                self.add("button", t="start here", act="baseline", arg=n.at.get("data-repo"))
            elif n.has("pr-files"):
                self.add("button", t=n.text(), act="view", arg=n.at.get("data-view", ""))
        elif n.has("repo-head"):
            self.repo_head(n)
        elif n.has("tl") or n.has("pr-thread"):
            head = n.find(cls="tl-head")
            self.add("talk", id=f"tl-{len(self.items)}", t=squash(inline(head)),
                     items=self.sub(without(n, head)), fold=n.tag == "details", bot=n.has("tl-bot"))
        elif n.tag == "details":
            head = n.find("summary")
            self.add("talk", id=f"fold-{len(self.items)}", t=squash(inline(head)) if head else [["more", "", ""]],
                     items=self.sub(without(n, head)), fold="open" not in n.at)
        elif n.has("peer"):
            was = self.anchor
            self.blocks(n)
            self.anchor = was
        elif n.has("pr-meta") or n.has("notes") or n.has("pr") or n.has("layer-pr") or n.has("review-verdict") or n.has("ask-kind"):
            self.add("p", t=squash(inline(n)), ind=ind)
        else:
            self.blocks(n, ind)

    def item(self, li, lead, ind):
        run, first = [], True

        def flush():
            nonlocal first
            t = squash(run)
            run.clear()
            if t or first:
                self.add("li" if first else "p", t=t, ind=ind if first else ind + len(lead), lead=lead if first else None)
                first = False

        for k in li.kids:
            if isinstance(k, str) or k.tag not in BLOCKS:
                run += inline(Node_of(k)) if isinstance(k, str) or k.tag in ("br", "img") else wrapped(k)
            elif k.tag == "p" and first:
                run += inline(k)
                flush()
            else:
                flush()
                self.block(k, ind + len(lead))
        flush()

    def repo_head(self, n):
        self.add("h", l=1, t=squash(inline(n.find("h1"))))
        meta = n.find(cls="meta")
        bits = []
        for s in meta.nodes() if meta else []:
            if s.tag == "span":
                look = "g" if s.has("add") else "r" if s.has("del") else "d"
                bits += [["  " if bits else "", "d", ""], [s.text(), look, ""]]
        if bits:
            self.add("p", t=bits, raw=True)
        start = n.find("button", "start-here")
        if start:
            self.block(start, 0)
        for k in n.nodes():
            if k.tag != "h1" and k is not meta:
                self.block(k, 0)

    def rows(self, table):
        out = []
        for tr in table.nodes():
            for r in [tr] if tr.tag == "tr" else tr.nodes():
                cells = [c for c in r.nodes() if c.tag == "td"]
                if r.has("hunk"):
                    out.append({"h": r.text()})
                elif r.has("draft"):
                    p = Page(self.doc, self.anchor)
                    p.blocks(cells[0])
                    out.append({"d": p.items})
                elif len(cells) == 3:
                    row = {"s": "+" if r.has("add") else "-" if r.has("del") else " ", "t": []}
                    for i, key in ((0, "o"), (1, "n")):
                        if (v := number(cells[i].text())) is not None:
                            row[key] = v
                    for k in cells[2].kids:
                        if isinstance(k, str):
                            row["t"].append([k])
                        elif not k.has("sig"):
                            m = re.search(r"color:(#[0-9a-f]{6})", k.at.get("style", ""))
                            row["t"].append([k.text(), m[1]] if m else [k.text()])
                    out.append(row)
        return out

    def file(self, n):
        repo = (self.anchor or {}).get("repo", "")
        path = n.at.get("data-path", "")
        st = n.find(cls="st")
        table = n.find("table", "diff")
        stat = {c: (x.text().strip("+−") if (x := n.find("span", c)) else "0") for c in ("add", "del")}
        self.add("file", id=n.at.get("id"), path=path, repo=repo, st=st.text() if st else "",
                 add=int(stat["add"] or 0), rm=int(stat["del"] or 0), open="open" in n.at,
                 rows=self.rows(table) if table else [{"h": "binary file"}])

    def quote(self, n):
        cap = n.find("figcaption")
        link = cap.find("a")
        path = re.sub(r":[\d-]+$", "", (link or cap).text().replace("outdated", "").strip())
        repo = (self.anchor or {}).get("repo", "")
        if not repo and "/" in path:
            repo, path = path.split("/", 1)
        table = n.find("table", "diff")
        note = n.find("p", "dim")
        self.add("quote", cap=squash(inline(cap)), path=path, repo=repo,
                 focus=link and link.at.get("data-focus"), go=link and link.at.get("href"),
                 rows=self.rows(table) if table else None, note=note and note.text())

    def draft(self, n):
        d = n.at
        repo = (self.anchor or {}).get("repo", "")
        pr = d.get("data-pr", "")
        span = d["data-start"] if d["data-start"] == d["data-end"] else d["data-start"] + "-" + d["data-end"]
        a = {"kind": "draft", "repo": repo, "path": d["data-path"], "start": int(d["data-start"]), "end": int(d["data-end"]),
             "section": (pr + "#" if pr else "") + d["data-draft"],
             "label": f"{repo + ' ' if repo else ''}draft ✎{d['data-n']} (id {d['data-draft']}){f' (PR #{pr})' if pr else ''} on {d['data-path']}:{span}"}
        x = self.add("draft", t=squash(inline(n.find(cls="draft-head"))), id=f"draft-{pr}-{d['data-draft']}",
                     items=self.sub(n.find(cls="draft-body"), **a, what=None))
        x["a"] = self.doc.anchor(a)

    def revs(self, n):
        rows = []

        def take(ol, depth, fold):
            for li in (x for x in ol.nodes() if x.tag == "li"):
                for k in li.nodes():
                    if k.tag == "button":
                        get = lambda c: (x.text() if (x := k.find(cls=c)) else "")
                        rows.append({
                            "v": view_of(k), "id": get("rev-id"), "sum": get("rev-sum"), "when": get("rev-when"),
                            "landed": k.find(cls="landed") is not None, "active": k.has("active"),
                            "layer": k.has("layer-head"), "foreign": "data-foreign" in k.at,
                            "add": number(get("add").strip("+")), "rm": number(get("del").strip("−")),
                            "depth": depth, "fold": fold})
                    elif k.tag == "ol":
                        take(k, depth + 1, fold)
                    elif k.tag == "details":
                        rows.append({"more": k.find("summary").text(), "depth": depth + 1})
                        key = len(rows)
                        rows[-1]["key"] = key
                        take(k.find("ol"), depth + 1, key)

        take(n.find("ol"), 0, None)
        self.add("revs", id=n.at.get("id"), t=n.find("summary").text(), open="open" in n.at, rows=rows)

    def ask(self, n):
        q = n.find(cls="ask-q")
        words = q.text().strip()
        first = words.split("\n")[0]
        what = "Do" if n.has("do") else "Ask"
        a = {"kind": "ask", "section": n.at.get("data-mark") or n.at["data-ask"],
             "label": f"{what} {n.at['data-ask']}: " + (first if len(first) <= 80 else first[:79] + "…")}
        was, self.anchor = self.anchor, a
        why = n.find(cls="ask-pick-why")
        self.add("ask", id=n.at["data-ask"], mark=a["section"], rig=n.at.get("data-rig"), todo=n.has("do"), words=words,
                 q=self.sub(q), pick=self.sub(why) if why else None,
                 choices=[[b.at["data-choice"], b.has("agent-pick")] for b in n.all("button") if "data-choice" in b.at])
        self.anchor = was


def Node_of(k):
    n = Node("span", {}, None)
    n.kids = [k]
    return n


def wrapped(k):
    return inline(Node_of(k))


def without(n, gone):
    m = Node(n.tag, n.at, n.up)
    m.kids = [k for k in n.kids if k is not gone]
    return m


def view_of(b):
    return b.at["data-view"].split(":", 1)[1] if "data-view" in b.at else None


class Doc:
    def __init__(self, source):
        self.anchors, self.seen, self.pages, self.lens, self.focus = [], {}, [], {}, {}
        root = Tree(source).root
        # Recto names each page on its tab, when there's more than one.
        names = {}
        nav = root.find("nav", "tabs")
        for b in nav.all("button") if nav else []:
            stat = b.find(cls="stat")
            names[b.at.get("data-tab")] = (squash(inline(without(b, stat))), b.at)
        for n in root.walk():
            if n.has("lens-marker"):
                i, _, v = n.at.get("data-lens", "").partition(":")
                self.lens[i] = v
            elif n.has("focus-marker"):
                i, _, v = n.at.get("data-focus", "").partition(":")
                self.focus[i] = v
        brief = root.find("details", "group-brief")
        if brief:
            self.page(brief, ":brief", "Briefing", "page", {"kind": "brief", "repo": "", "what": "Briefing", "label": "Briefing"})
        for n in root.walk():
            if n.has("group-tour"):
                if not (n.tag == "section" and n.has("doc")):
                    self.page(n, ":group-tour", "Tour", "page", {"kind": "tour", "repo": "", "what": "Tour", "label": "Tour"})
                    continue
            if n.tag != "section":
                continue
            id = n.at.get("id", "")
            name = re.sub(r"^●\s*", "", plain(names[id][0])) if id in names else ""
            if n.has("doc"):
                repo, doc = n.at.get("data-repo", ""), n.at.get("data-doc", "")
                label = n.find(cls="tour-label")
                name = name or (label.text().strip() if label else doc)
                art = n.find("article")
                if art and art.has("tour"):
                    what = repo + " tour" if repo else "Tour"
                    a = {"kind": "tour", "repo": repo, "what": what, "label": what}
                else:
                    a = {"kind": "doc", "repo": repo, "path": doc, "what": name, "label": name}
                self.page(n, id or doc, name, "page", a)
            elif n.has("repo"):
                repo = n.at.get("data-repo", "")
                p = self.page(n, id, repo, "code", {"kind": "text", "repo": repo, "label": repo})
                files = [x for x in p["items"] if x["k"] == "file"]
                p["index"], p["files"] = id[5:], len(files)
                p["add"], p["rm"] = sum(f.get("add", 0) for f in files), sum(f.get("rm", 0) for f in files)
            elif n.has("pr"):
                b = n.find(cls="pr-meta")
                repo = b.find("b").text() if b and b.find("b") else ""
                self.page(n, id, name or n.find("h1").text(), "pr", {"kind": "text", "repo": repo, "label": repo})
        if not self.pages:
            self.page(root, ":page", "Page", "page", {"kind": "text", "repo": "", "label": "the page"})

    def page(self, node, id, name, kind, anchor):
        p = Page(self, anchor)
        p.blocks(node)
        page = {"id": id, "name": name, "kind": kind, "items": p.items}
        self.pages.append(page)
        return page

    def anchor(self, a):
        a = {k: v for k, v in a.items() if k != "what" and v not in (None, "")}
        key = json.dumps(a, sort_keys=True)
        if key not in self.seen:
            self.anchors.append(a)
            self.seen[key] = len(self.anchors)
        return self.seen[key]


def resolve(rig, doc, comments, views):
    """Where each comment on code has moved to, by the stamp taken with it."""
    index = {p["name"]: p["index"] for p in doc.pages if p["kind"] == "code"}
    asked, query = [], []
    for c in comments:
        a = c["anchor"]
        if a["kind"] == "diff" and a.get("stamp") and a.get("repo") in index:
            i = index[a["repo"]]
            view = views.get(i, doc.lens.get(i, ""))
            query.append("s=" + quote(f"{i}|{view}|{a['path']}|{json.dumps(a['stamp'])}", safe=""))
            asked.append(c)
    if not asked:
        return
    try:
        answers = get_json(f"/v1/surface/{quote(rig)}/resolve?" + "&".join(query))
    except (RuntimeError, ValueError):
        return
    for c, a in zip(asked, answers):
        if a and a.get("outdated"):
            c["outdated"] = True
        elif a and a.get("start"):
            c["anchor"]["start"], c["anchor"]["end"] = a["start"], a["end"]


def page(rig, opts):
    views = opts.get("views") or {}
    q = "&".join("view=" + quote(f"{i}:{v}", safe="") for i, v in sorted(views.items()))
    with ThreadPoolExecutor(8) as pool:
        surface = pool.submit(call, "GET", f"/v1/surface/{quote(rig)}/fragment" + ("?" + q if q else ""))
        comments = pool.submit(get_json, f"/v1/comments/{quote(rig)}")
        rigs = pool.submit(get_json, "/v1/rigs?local=1")
        code, out, err = surface.result()
        if code:
            raise RuntimeError(re.sub(r"<[^>]*>", " ", out.decode(errors="replace")).strip() or err)
        doc = Doc(out.decode())
        cs = comments.result()["comments"] or []
        resolve(rig, doc, cs, views)
        for c in cs:
            c["anchor"].pop("stamp", None)
        asking = {i["rig"] for p in doc.pages for i in p["items"] if i.get("rig")}
        peers = {r: pool.submit(get_json, f"/v1/comments/{quote(r)}") for r in sorted(asking)}
        rows = [{k: r.get(k) for k in ("slug", "id", "title", "kind", "status", "live")} for r in rigs.result()["rigs"] or []]
        watch = [p for r in [rig, *sorted(asking)] for p in watched(r)]
        data = {"rig": rig, "watch": watch, "pages": doc.pages, "anchors": doc.anchors, "lens": doc.lens, "focus": doc.focus,
                "comments": cs, "peers": {r: f.result()["comments"] or [] for r, f in peers.items()}, "rigs": rows}
    text = json.dumps(data, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
    have = hashlib.sha1(text.encode()).hexdigest()
    if have == opts.get("have"):
        return json.dumps({"same": True})
    return text[:-1] + f',"have":"{have}"}}'


def image(rig, href):
    dir = pathlib.Path(os.environ.get("XDG_CACHE_HOME") or pathlib.Path.home() / ".cache") / "rex-pages"
    dir.mkdir(parents=True, exist_ok=True)
    ext = pathlib.PurePosixPath(href.split("?")[0]).suffix or ".png"
    path = dir / (hashlib.sha256(href.encode()).hexdigest()[:32] + ext)
    if not path.exists():
        code, out, err = call("GET", f"/v1/surface/{quote(rig)}/{href}")
        if code or not out:
            raise RuntimeError(err or "no such picture")
        tmp = path.with_suffix(f".{os.getpid()}")
        tmp.write_bytes(out)
        tmp.replace(path)
    return str(path)


def watched(rig):
    """The files that change when a rig's page would, for the block to look at cheaply."""
    base = pathlib.Path.home() / "workspaces" / rig
    state = pathlib.Path(os.environ.get("XDG_STATE_HOME") or pathlib.Path.home() / ".local/state") / "recto/workspaces"
    out = [base / ".rig/comments.jsonl", base / ".rig/manifest.toml", base / "manifest.toml"]
    for root in [base, *(d for d in base.iterdir() if (d / ".jj").exists() or (d / ".git").exists())]:
        out.append(state / (hashlib.sha256(str(root.resolve()).encode()).hexdigest() + ".json"))
        out.append(root / ".jj/working_copy/checkout")
    return [str(p) for p in out if p.exists() or p.suffix == ".json" or p.name == "comments.jsonl"]


def run(args):
    if args[:1] == ["page"]:
        return page(args[1], json.loads(args[2]) if len(args) > 2 else {})
    if args[:1] == ["image"]:
        return json.dumps(image(args[1], args[2]))
    if args[:1] == ["call"]:
        code, out, err = call(*args[1:])
        if not code:
            return out.decode()
        try:
            err = json.loads(out)["error"]
        except (ValueError, KeyError, TypeError):
            err = out.decode(errors="replace").strip() or err
        raise RuntimeError(err)
    raise RuntimeError(__doc__)


def to_background():
    """Return in a child of its own session, with a minute to live.

    Rex kills what's left of a command's process group when the command exits, so
    the parent only exits once the child is out of the group.
    """
    ready, tell = os.pipe()
    if os.fork():
        os.close(tell)
        os.read(ready, 1)
        os._exit(0)
    os.setsid()
    signal.alarm(60)
    os.write(tell, b".")
    null = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(null, fd)


def main(args):
    to_background()
    out = pathlib.Path(args[0])
    try:
        reply = '{"ok":true,"data":' + run(args[1:]) + "}"
    except Exception as e:  # whatever went wrong, the block is waiting to hear it
        reply = json.dumps({"ok": False, "error": str(e) or type(e).__name__})
    out.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = out.with_suffix(".tmp")
    tmp.write_text(reply)
    tmp.chmod(0o600)
    tmp.replace(out)


if __name__ == "__main__":
    main(sys.argv[1:])
