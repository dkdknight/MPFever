"""Offline test of the Linux home folder's name left in the reports (0.9.14, #688; launcher/Reporter.cs Redact.homePath, Text).

#688 (2026-12-28, two players on Linux with Proton): the cleaning of a problem report only knew the Windows account's name in
"\\Users\\<name>". Under Wine or Proton the game writes Linux paths ("Saving to file Z:/home/<name>/.local/share/Steam/userdata/
...", "folders: Z:\\home\\<name>\\..."), and the name of the home folder is not the account Windows programs see there (Proton's
is "steamuser"): it stayed in the logs of 9 stored reports, public through their issues' links. Whatever follows a folder "home"
at the root of a path ("Z:/home/<name>/", "Z:\\home\\<name>\\", "/home/<name>/") is now replaced by "user"; a folder "home"
inside a path or a web address is left alone.

The pattern is read from Reporter.cs and run here on the shapes found in the reports; the launcher's self-test (RunRedact) runs
the real Redact.Text.
Run: python tests/test_redacthome0914.py
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (" (" + got + ")" if got and not cond else ""))
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


rp = read("launcher", "Reporter.cs")
st = read("launcher", "SelfTest.cs")
m = re.search(r'static readonly Regex homePath = new Regex\(@"((?:[^"]|"")*)", RegexOptions\.Compiled\);', rp)
check(m is not None, "Reporter.cs: the pattern of a Linux home folder")
if m is None:
    print("\n1 failure(s)")
    sys.exit(1)
pattern = re.compile(m.group(1).replace('""', '"'))


def clean(s):
    return pattern.sub(lambda x: x.group(1) + "user", s)


NAME = "tux-fan"   # (a made-up name: the reports' own are not written here)
cases = [
    ("Saving to file Z:/home/%s/.local/share/Steam/userdata/account-1a2b3c/3493540/local/save/x.sav", "Saving to file Z:/home/user/.local/share/Steam/userdata/account-1a2b3c/3493540/local/save/x.sav"),
    ("Writing shader cache to Z:/home/%s/.local/share/Steam/userdata/account-1a2b3c/x", "Writing shader cache to Z:/home/user/.local/share/Steam/userdata/account-1a2b3c/x"),
    ("mod folders: Z:\\home\\%s\\.local\\share\\Steam", "mod folders: Z:\\home\\user\\.local\\share\\Steam"),
    ('dir = "Z:\\\\home\\\\%s\\\\.local"', 'dir = "Z:\\\\home\\\\user\\\\.local"'),
    ("/home/%s/mpfever/server.log", "/home/user/mpfever/server.log"),
    ("MPFEVER_DIR=/home/%s", "MPFEVER_DIR=/home/user"),
    ('path "/home/%s" given', 'path "/home/user" given'),
    ("first line\n/home/%s\nlast line", "first line\n/home/user\nlast line"),
    ("PATH=/home/%s:/usr/bin", "PATH=/home/user:/usr/bin"),
    ("found (/home/%s), then /home/%s, and [/home/%s]", "found (/home/user), then /home/user, and [/home/user]"),
]
for raw, want in cases:
    got = clean(raw.replace("%s", NAME))
    check(got == want and NAME not in got, "the name taken out: " + raw.replace("%s", "<name>").replace("\n", "\\n")[:70], got)
kept = [
    "https://example.net/home/page",
    "res/home/textures/a.tga",
    "C:\\Users\\user\\AppData\\Local\\home\\x",
    "Z:/home/user/.local",
    "go /home/ now",
    "homepage /homework/x",
]
for raw in kept:
    check(clean(raw) == raw, "left alone: " + raw, clean(raw))
check(clean(clean("Z:/home/%s/a" % NAME)) == "Z:/home/user/a", "cleaning twice changes nothing more")
check(clean("/home/%s" % NAME) == "/home/user" and clean("x /home/%s" % NAME) == "x /home/user", "at the very end of a text too")

tx = rp[rp.index("public static string Text(string s)"):]
tx = tx[:tx.index("\n        }\n")]
check('s = homePath.Replace(s, x => x.Groups[1].Value + "user");' in tx
      and tx.index('s = userPath.Replace(s, x => x.Groups[1].Value + "user");') < tx.index("s = homePath.Replace("), "Redact.Text: applied to every text of a report, after the Windows account")
check("if (Redact.IsText(e.Name)) Redact.Copy(src, dst);" in rp, "  every text file of a report still goes through it")
check('"report: a Linux home folder\'s name in paths ("' in st and "Z:/home/tux-fan/.local/share/Steam/x" in st, "launcher self-test (RunRedact) runs it")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
