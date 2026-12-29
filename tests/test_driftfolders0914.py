"""Offline test: tools/drift_diff.py does not take the other games' kept files for a session folder's own (0.9.14).

Since 0.9.13 a session folder keeps the other games' files of a drift next to its own:
    <session>/drift_<check>_steps.txt, drift_<check>_ops.txt                  this game's
    <session>/players_drift/<player>/c<check>/drift_<check>_steps.txt, ...    another game's
The tool looked for drift_*_steps.txt everywhere below the folder it was given and kept, for a check, the last folder found: given
the session folder, it took players_drift/<player>/c<check>/ in place of the session's own files, and compared the other player's
files with themselves. Found on #687 (2026-12-28): "the steps' entity operations are alike in every step both games kept" for
check 1321, whose operations differ at step 78517 once each game's files are put apart; the same on #690. Every "alike" answered
on a session folder of 0.9.13 was wrong that way.

Now players_drift is not walked into from above (given itself, players_drift/<player> is read as before), and one game's files
compared with themselves are refused instead of answered "alike".

The tool's real functions run here on folders made on the spot.
Run: python tests/test_driftfolders0914.py
"""
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import drift_diff  # noqa: E402

fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def write(folder, n, step_ops):
    """One game's files of check n: step 100 alike everywhere, step 101 with the operations given."""
    os.makedirs(folder, exist_ok=True)
    adds = sum(1 for o in step_ops if o[0].startswith("+"))
    with open(os.path.join(folder, "drift_%d_steps.txt" % n), "w") as f:
        f.write("header\nstep 100 queue 5 10 20 adds 1 rems 0 set 1\n")
        f.write("step 101 queue 3 30 1 adds %d rems %d set %d\n" % (adds, len(step_ops) - adds, len(step_ops) * 7 + adds))
    with open(os.path.join(folder, "drift_%d_ops.txt" % n), "w") as f:
        f.write("header\n100 +5 AnimalMoveSystem.ecs 2bc0239\n")
        for o, s, c in step_ops:
            f.write("101 %s %s %s\n" % (o, s, c))


def old_find_all(folder):
    """The tool's search before 0.9.14, to show the fault."""
    import re
    found = {}
    for dp, dn, fn in os.walk(folder):
        for f in fn:
            m = re.match(r"drift_(\d+)_steps\.txt$", f)
            if m:
                found[int(m.group(1))] = dp
    return found


MINE = [("+10", "LandVehicleMoveSystem.ecs", "2bc0239")]
OTHER = [("+10", "LandVehicleMoveSystem.ecs", "2bc0239"), ("+11", "GameScriptSystem.ecs", "b4c8e5")]
root = tempfile.mkdtemp()
session = os.path.join(root, "session", "host-184022-42cd26")
write(session, 7, MINE)                                              # this game's files of check 7
kept = os.path.join(session, "players_drift", "Bob")
write(os.path.join(kept, "c7"), 7, OTHER)                            # Bob's files of check 7, kept by the host
write(os.path.join(kept, "c9"), 9, OTHER)                            # and of check 9, which this game did not write

old = old_find_all(session)
check(os.path.normpath(old[7]) == os.path.normpath(os.path.join(kept, "c7")), "repro (#687): the old search gives Bob's folder as the session's own check 7", old[7])
found = drift_diff.find_all(session)
check(os.path.normpath(found.get(7, "")) == os.path.normpath(session), "fix: the session folder's check 7 is its own files", str(found))
check(9 not in found, "  a check only the other game wrote is not the session's", str(found))
fb = drift_diff.find_all(kept)
check(sorted(fb) == [7, 9] and os.path.normpath(fb[7]) == os.path.normpath(os.path.join(kept, "c7")), "  players_drift/<player>, given itself, is read as before", str(fb))
check(sorted(drift_diff.find_all(os.path.join(root, "session"))) == [7], "  a report's folder above the session: the same")

buf = []
r = drift_diff.compare(session, kept, 7, out=buf.append)
txt = "\n".join(buf)
check(r is not None and r["first_ops_step"] == 101, "the session against the kept files: the step that differs is found", txt)
check("+11 by GameScriptSystem.ecs" in txt and "alike in every step" not in txt.split("\n")[1], "  with the entity one game alone made", txt)
buf = []
r = drift_diff.compare(session, kept, out=buf.append)
check(r is not None and r["check"] == 7 and r["first_ops_step"] == 101, "  without a check given: the latest both wrote (7, not Bob's 9)", "\n".join(buf))

buf = []
r = drift_diff.compare(session, session, 7, out=buf.append)
check(r is None and "same files" in "\n".join(buf), "one game's files against themselves: refused, not \"alike\"", "\n".join(buf))
buf = []
r = drift_diff.compare(kept, os.path.join(kept, "c7"), 7, out=buf.append)
check(r is None and "same files" in "\n".join(buf), "  by two ways to the same folder too", "\n".join(buf))

# two games whose files are alike are still told alike
other_pc = os.path.join(root, "other", "player-184030-aa11bb")
write(other_pc, 7, MINE)
buf = []
r = drift_diff.compare(session, other_pc, 7, out=buf.append)
check(r is not None and r["first_ops_step"] is None and "alike in every step" in "\n".join(buf), "two games with the same operations: alike, as before", "\n".join(buf))

src = open(os.path.join(HERE, "..", "tools", "drift_diff.py"), encoding="utf-8").read()
check('dn[:] = [d for d in dn if d.lower() != "players_drift"]' in src, "the tool: players_drift not walked into from above")
check("<session folder>/players_drift/<player>" in src, "  its usage text says how to compare with the kept files")

print("all ok" if not fails else f"{len(fails)} failed")
sys.exit(1 if fails else 0)
