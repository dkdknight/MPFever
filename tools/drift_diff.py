"""Where two games of a session parted (the drift diagnostic of 0.8.2, MPFEVER_DRIFTDIAG, on by default).

When the host's check finds a lasting difference, every game writes, in its session folder (and so in « Report a problem »):
    drift_<check>_steps.txt   the digest of each of the last 16384 simulation steps: the free-id queue (size, sum, hash) and the
                              step's entity additions and removals (counts, an order-free hash of their ids)
    drift_<check>_ops.txt     the last 131072 entities the simulation's engine added (+) or removed (-): step, id, the engine
                              system whose update made it (its class name, the same on Steam, GOG and Epic), caller; since
                              0.9.1 also each command the simulation applied ("<step> c<kind> loop|script -")
    sdump_drift_<0..2>.txt    the mod's dump of that check (people, town buildings, vehicles, game scripts)
This compares two games' files of the same check:
  1. the first step whose additions/removals differ (an entity made or removed on one game only, or at another step);
  2. that step's operations on each game, those of one game only first, with the system that made them;
  3. the commands each game applied just before that step (0.9.1: a command of one game only is marked);
  4. the first step whose free-id queue differs (from there every new entity takes another id: people, town buildings).

    python tools/drift_diff.py <folder of game A> <folder of game B> [check]
    (a folder: a session folder, or a report's folder, or a player's folder in a report; searched below for drift_*_steps.txt)
    Since 0.9.13 a session folder also keeps the other games' files of a drift (players_drift/<player>/c<check>/): they are
    not read as that folder's own (0.9.14). To compare a game with another one's files it keeps:
    python tools/drift_diff.py <session folder> <session folder>/players_drift/<player> [check]
"""
import collections, os, re, sys


def find_all(folder):
    """{check: the folder that holds its files} below `folder`.
    (0.9.14, found on #687 and #690) The other games' files a session folder keeps since 0.9.13 (players_drift/<player>/
    c<check>/) are not this game's: walked into, they took the place of the session's own files of the same check, and the
    tool compared the other player's files with themselves ("alike in every step": #687's check 1321, whose operations differ
    at step 78517). Not walked into from above; given itself (players_drift/<player>), the folder is read as before."""
    found = {}
    for dp, dn, fn in os.walk(folder):
        dn[:] = [d for d in dn if d.lower() != "players_drift"]
        for f in fn:
            m = re.match(r"drift_(\d+)_steps\.txt$", f)
            if m:
                found[int(m.group(1))] = dp
    return found


def pick(dir_a, dir_b, check=None):
    """The check to compare: the one asked for, else the latest both games wrote, else the latest of each (the steps are
    numbered alike on every game: two dumps whose steps overlap compare all the same)."""
    fa, fb = find_all(dir_a), find_all(dir_b)
    if check is not None:
        return (check, fa.get(check), check, fb.get(check))
    common = sorted(set(fa) & set(fb))
    if common:
        n = common[-1]
        return (n, fa[n], n, fb[n])
    na = max(fa) if fa else None
    nb = max(fb) if fb else None
    return (na, fa.get(na), nb, fb.get(nb))


def ids_file(path):
    """ids_<check>.txt: {entity id: what it is} (0.9.13); empty when the file is not there."""
    out = {}
    if os.path.exists(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            for l in f:
                m = re.match(r"(\d+) = (.*)", l.rstrip("\r\n"))
                if m:
                    out[m.group(1)] = m.group(2)
    return out


STEP = re.compile(r"step (\d+) queue (\d+) (\d+) (\d+) adds (\d+) rems (\d+) set (\d+)")
# (0.8.18) the batch the step was made in: this game's state (0/1, the first seen since the load), place in the batch, the loop's
# commands applied in that batch
BATCH = re.compile(r" batch s(\d)k(\d+) cmds (\d+)")
OP = re.compile(r"(\d+) ([+-])(-?\d+) (\S+) (\S+)")
# (0.9.1, #150) a command the simulation applied, its kind ("loop": at the start of a batch; "script": sent by a game script)
CMD = re.compile(r"(\d+) c(\d+) (loop|script) -")


def steps(path):
    out = {}
    for l in open(path, encoding="utf-8", errors="replace"):
        m = STEP.match(l)
        if m:
            s = int(m.group(1))
            # (0.8.3: "step 0" holds what the engine did outside its steps, while a game loaded: not a step, each game has its own)
            if s == 0:
                continue
            out[s] = {"queue": (int(m.group(2)), int(m.group(3)), int(m.group(4))), "ops": (int(m.group(5)), int(m.group(6)), int(m.group(7)))}
            b = BATCH.search(l)
            if b:
                out[s]["batch"] = (int(b.group(1)), int(b.group(2)), int(b.group(3)))
    return out


def ops(path):
    by = collections.defaultdict(list)
    for l in open(path, encoding="utf-8", errors="replace"):
        m = OP.match(l)
        if m and int(m.group(1)) != 0:
            by[int(m.group(1))].append((m.group(2) + m.group(3), m.group(4), m.group(5)))
    return by


def cmds(path):
    """The commands noted in each step's entry (0.9.1): {step: ["27 loop", ...]} (an entry holds the step, then the commands
    applied before the next one)."""
    by = collections.defaultdict(list)
    for l in open(path, encoding="utf-8", errors="replace"):
        m = CMD.match(l)
        if m and int(m.group(1)) != 0:
            by[int(m.group(1))].append(m.group(2) + " " + m.group(3))
    return by


# (0.9.14, #692 #694 #688) drift_<check>_src.txt, the mod's own note of who sent what (MPFEVER_RINGSRC): one part per Lua state
# of the simulation ("# state A|B from step <a> to step <b> ..."), "= <hash> <script>" names a script, "total <hash> create <n>
# destroy <n> move <n> state <n>" its custom entity commands since the load, then "<step> e <script> <id> <name> x<n>" (a script
# event applied), "<step> c <script> x<n> [create <n>] [destroy <n>] [move <n>] [state <n>]" (commands that script sent in that
# step) and "<step> + x<n>" (more of that step, counted only)
SRC_STATE = re.compile(r"# state (\S+) from step (-?\d+) to step (-?\d+) ")
SRC_NAME = re.compile(r"= (\S+) (.*)")
SRC_TOTAL = re.compile(r"total (\S+) create (\d+) destroy (\d+) move (\d+) state (\d+)")
SRC_EV = re.compile(r"(\d+) e (\S+) (\S+) (\S+) x(\d+)$")
SRC_CMD = re.compile(r"(\d+) c (\S+) x(\d+)((?: (?:create|destroy|move|state) \d+)*)$")
SRC_MORE = re.compile(r"(\d+) \+ x(\d+)$")


def src_file(path):
    """drift_<check>_src.txt read: None when the file is not there, else {"steps": {step: Counter of what was noted},
    "lo", "hi": the steps every part holds whole (lo < step <= hi), "states": parts in the file (2: both Lua states),
    "totals": {script: [create, destroy, move, state]}}. A script is shown by its name where the file gives it."""
    if not os.path.exists(path):
        return None
    names, raw, totals, parts = {}, [], collections.defaultdict(lambda: [0, 0, 0, 0]), []
    with open(path, encoding="utf-8", errors="replace") as f:
        for l in f:
            l = l.rstrip("\r\n")
            m = SRC_STATE.match(l)
            if m:
                parts.append((int(m.group(2)), int(m.group(3))))
                continue
            m = SRC_NAME.match(l)
            if m:
                names[m.group(1)] = m.group(2)
                continue
            m = SRC_TOTAL.match(l)
            if m:
                for i in range(4):
                    totals[m.group(1)][i] += int(m.group(2 + i))
                continue
            m = SRC_EV.match(l)
            if m:
                raw.append((int(m.group(1)), ("event", m.group(2), m.group(3) + "/" + m.group(4)), int(m.group(5))))
                continue
            m = SRC_CMD.match(l)
            if m:
                raw.append((int(m.group(1)), ("commands", m.group(2), ""), int(m.group(3))))
                for word, k in re.findall(r"(create|destroy|move|state) (\d+)", m.group(4)):
                    raw.append((int(m.group(1)), ("custom entity " + word, m.group(2), ""), int(k)))
                continue
            m = SRC_MORE.match(l)
            if m:
                raw.append((int(m.group(1)), ("more, counted only", "", ""), int(m.group(2))))
    by = collections.defaultdict(collections.Counter)
    for step, (what, script, detail), n in raw:
        by[step][" ".join(x for x in (what, names.get(script, script), detail) if x)] += n
    return {"steps": by, "lo": max((p[0] for p in parts), default=-1), "hi": min((p[1] for p in parts), default=-1), "states": len(parts),
            "totals": {names.get(h, h): t for h, t in totals.items()}}


def src_report(pa, na, pb, nb, ref, res, out):
    """What the mod noted on each game around step `ref`, and the first step where the two games' notes differ."""
    a, b = src_file(os.path.join(pa, "drift_%d_src.txt" % na)), src_file(os.path.join(pb, "drift_%d_src.txt" % nb))
    if a is None and b is None:
        return

    def show(c):
        return ", ".join("%s x%d" % kv for kv in sorted(c.items())) or "-"

    def at(g, x):
        return +g["steps"].get(x, collections.Counter()) if g else collections.Counter()

    out("who sent what (drift_<check>_src.txt, the mod's note: its steps are game time / 200, a command sent in a step is applied in"
        " the next ones):")
    for label, g in (("A", a), ("B", b)):
        if g is None:
            out("  %s: no file (a game before 0.9.14, or MPFEVER_RINGSRC=0)" % label)
        elif g["states"] < 2:
            out("  %s: one Lua state's part only (%d): the other state's batches are missing" % (label, g["states"]))
    if ref is not None:
        rows = []
        for x in range(ref - 4, ref + 2):
            ca, cb = at(a, x), at(b, x)
            rows.append((x, dict(ca), dict(cb)))
            if ca or cb:
                out("  step %d: A %s | B %s%s" % (x, show(ca), show(cb), "" if ca == cb else "   <- NOT THE SAME"))
        if not any(r[1] or r[2] for r in rows):
            out("  nothing noted in steps %d to %d on either game" % (ref - 4, ref + 1))
        res["src_rows"] = rows
    if a and b:
        lo, hi = max(a["lo"], b["lo"]), min(a["hi"], b["hi"])
        both = sorted(x for x in set(a["steps"]) | set(b["steps"]) if lo < x <= hi)
        first = next((x for x in both if at(a, x) != at(b, x)), None)
        res["src_first"] = first
        if first is None:
            out("  the two games noted the same events and commands in every step both hold (%d to %d)" % (lo + 1, hi))
        else:
            out("  FIRST STEP WHOSE NOTES DIFFER: %d (of the steps both hold, %d to %d)" % (first, lo + 1, hi))
            out("    A %s" % show(at(a, first)))
            out("    B %s" % show(at(b, first)))
    for label, g in (("A", a), ("B", b)):
        if g and g["totals"]:
            out("  %s, custom entity commands since the load: %s" % (label, "; ".join(
                "%s create %d destroy %d move %d state %d" % ((k,) + tuple(v)) for k, v in sorted(g["totals"].items()))))
    res["src_totals"] = ((a or {}).get("totals"), (b or {}).get("totals"))


def compare(dir_a, dir_b, check=None, out=print):
    na, pa, nb, pb = pick(dir_a, dir_b, check)
    if not pa or not pb:
        out("no drift files in both folders (A: %s, B: %s)" % (na, nb))
        return None
    # (0.9.14) one game's files against themselves say nothing: never answered "alike"
    if na == nb and os.path.normcase(os.path.abspath(pa)) == os.path.normcase(os.path.abspath(pb)):
        out("both folders lead to the same files of check %d (%s): give each game's own folder" % (na, pa))
        return None
    sa, sb = steps(os.path.join(pa, "drift_%d_steps.txt" % na)), steps(os.path.join(pb, "drift_%d_steps.txt" % nb))
    common = sorted(set(sa) & set(sb))
    out("checks %d (A) and %d (B): %d steps in common (%s .. %s)" % (na, nb, len(common), common[0] if common else "-", common[-1] if common else "-"))
    first_ops = next((s for s in common if sa[s]["ops"] != sb[s]["ops"]), None)
    first_q = next((s for s in common if sa[s]["queue"] != sb[s]["queue"]), None)
    res = {"check": na, "check_b": nb, "first_ops_step": first_ops, "first_queue_step": first_q, "only_a": [], "only_b": []}
    if first_ops is None:
        out("the steps' entity operations are alike in every step both games kept")
    else:
        out("FIRST STEP WHOSE ENTITY OPERATIONS DIFFER: %d (A adds/rems %d/%d, B %d/%d)" % (first_ops, sa[first_ops]["ops"][0], sa[first_ops]["ops"][1], sb[first_ops]["ops"][0], sb[first_ops]["ops"][1]))
        oa = ops(os.path.join(pa, "drift_%d_ops.txt" % na)).get(first_ops, [])
        ob = ops(os.path.join(pb, "drift_%d_ops.txt" % nb)).get(first_ops, [])
        ca = collections.Counter((o, s) for o, s, _ in oa)
        cb = collections.Counter((o, s) for o, s, _ in ob)
        res["only_a"] = sorted((ca - cb).elements())
        res["only_b"] = sorted((cb - ca).elements())
        if not oa and not ob:
            out("  (that step's operations are older than the rings: only the digests show it)")
        out("  on A only: " + (", ".join("%s by %s" % x for x in res["only_a"][:20]) or "-"))
        out("  on B only: " + (", ".join("%s by %s" % x for x in res["only_b"][:20]) or "-"))
        # (0.9.13) what those entities are, from each game's ids_<check>.txt (the mod writes it at the dump: components, name,
        # construction file, model, line, place of the entities of the ring's last steps)
        for label, folder, n, only in (("A", pa, na, res["only_a"]), ("B", pb, nb, res["only_b"])):
            names = ids_file(os.path.join(folder, "ids_%d.txt" % n))
            for o, _ in only[:20]:
                what = names.get(o.lstrip("+-"))
                if what:
                    out("    %s %s is: %s" % (label, o, what))
        systems = collections.Counter(s for _, s in res["only_a"] + res["only_b"])
        out("  systems involved: " + (", ".join("%s (%d)" % kv for kv in systems.most_common()) or "-"))
        # (0.8.6, #272) the same work in another order: both games made as many additions and removals from the same places
        # (system and caller), only the ids differ (each took the free ids in its own order). Two actions applied in another
        # order at that step, not a computation that differs: the order of each game's operations made outside the engine's
        # systems ("-": commands, builds, terrain) follows, with their callers.
        ka = collections.Counter((o[0], s, c) for o, s, c in oa)
        kb = collections.Counter((o[0], s, c) for o, s, c in ob)
        res["same_work_other_order"] = bool(oa) and ka == kb
        if res["same_work_other_order"]:
            out("  SAME WORK, OTHER ORDER: both games added and removed as many entities from the same systems and callers;")
            out("  only the order differs (two actions applied in another order at this step?). Outside the systems:")
        if oa or ob:
            sa_ = [("%s@%s" % (o, c)) for o, s, c in oa if s == "-"]
            sb_ = [("%s@%s" % (o, c)) for o, s, c in ob if s == "-"]
            if sa_ or sb_:
                out("  A, in order: " + (" ".join(sa_[:30]) or "-"))
                out("  B, in order: " + (" ".join(sb_[:30]) or "-"))
                ca_ = [c for o, s, c in oa if s == "-"]
                cb_ = [c for o, s, c in ob if s == "-"]
                res["callers_a"], res["callers_b"] = ca_, cb_
    # (0.8.18) the batches of both games before the first difference: where they ended, which state made them, commands in them
    ref = first_ops if first_ops is not None else first_q
    if ref is not None and any("batch" in sa.get(x, {}) for x in common):
        win = [x for x in common if ref - 24 <= x <= ref]
        if win:
            a0, b0 = sa[win[0]].get("batch", (0, 0, 0))[0], sb[win[0]].get("batch", (0, 0, 0))[0]
            same_cut = sum(1 for x in win if sa[x].get("batch", (0, 0, 0))[1] == sb[x].get("batch", (0, 0, 0))[1])
            same_state = sum(1 for x in win if (sa[x].get("batch", (0, 0, 0))[0] ^ a0) == (sb[x].get("batch", (0, 0, 0))[0] ^ b0))
            out("  batches of the last %d steps: same place in the batch %d, same state (relative) %d" % (len(win), same_cut, same_state))
            for x in win[-12:]:
                ba, bb = sa[x].get("batch"), sb[x].get("batch")
                out("    step %d  A s%dk%d cmds %d | B s%dk%d cmds %d" % ((x,) + (ba or (-1, -1, -1)) + (bb or (-1, -1, -1))))
            res["batches_same_cut"], res["batches_same_state"], res["batches_window"] = same_cut, same_state, len(win)
    # (0.9.1, #150) the commands each game applied just before the first difference (a command of one game only there?): the
    # entry of step X holds the commands applied before step X + 1
    if ref is not None:
        qa, qb = cmds(os.path.join(pa, "drift_%d_ops.txt" % na)), cmds(os.path.join(pb, "drift_%d_ops.txt" % nb))
        if qa or qb:
            rows = []
            for x in range(ref - 3, ref + 1):
                la, lb = qa.get(x, []), qb.get(x, [])
                rows.append((x, la, lb))
                out("  commands applied after step %d: A %s | B %s%s" % (x, ", ".join(la) or "-", ", ".join(lb) or "-",
                                                                        "" if sorted(la) == sorted(lb) else "   <- NOT THE SAME"))
            res["commands"] = rows
    # (0.9.14, #692 #694 #688) who sent them: the script events and the scripts' commands each game's mod noted around that step
    src_report(pa, na, pb, nb, ref, res, out)
    if first_q is not None:
        out("first step whose free-id queue differs: %d (A %s, B %s)" % (first_q, sa[first_q]["queue"], sb[first_q]["queue"]))
    else:
        out("the free-id queues are alike in every step both games kept")
    return res


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(2)
    r = compare(sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else None)
    sys.exit(0 if r is not None else 1)
