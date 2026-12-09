#!/usr/bin/env python3
"""new-world: asks for a NEW world to be made by the server itself, with no game window to click through.

  docker compose run --rm mpfever-server new-world --name myworld --climate temperate --size medium --seed Hello
  docker compose exec mpfever-server mpfever-admin new-world --name myworld ...        (the same, from a running server)

It writes the request (/data/srv/newworld.txt: one key=value per line) and nothing else. The next start of the server with SRV_WORLD=<name> (docker compose up -d)
finds no savegame of that name and the request: the game's own map generator runs in the container (the same one as the game's New Game page: same climates,
same sizes, same seeds), the world is saved under that name, the server restarts once and opens it as any other world. The request is removed when it is done or fails.

  --name NAME        the world's name (the savegame; default: SRV_WORLD)
  --climate C        temperate (default), dry, tropical, subarctic
  --size S           tiny, small, medium (default), large, very-large, huge, megalomaniac, gigantomaniac (or 1-8)
  --format F         square (default), 1:2, 1:3, 1:4, 1:5 (or 1-5)
  --seed TEXT        the map's seed (letters and digits; default: random)
  --year Y           the start year: 1900, 1910 ... 2020 (default: the game's)
  --towns N          1 (few) to 5 (many): the density of towns        --industries N   1 to 5: the density of industries
  --mountains N | --lakes N | --rivers N    1 to 5 (the terrain generator's own sliders; not every climate has all three)
  --tutorial on|off  the game's tutorial (default off: it makes no sense on a server)
  --param KEY=N      any other setting of the game's New Game page (the game's own key and 1-based index, e.g. advancedOptions.cargoIncome=4)
  --replace          the savegame of that name exists: it is moved to /data/srv/replaced-worlds first (only while the server is stopped)
  --cancel           removes a request that was not carried out yet
Exit status: 0 the request is written, 2 a wrong option, 3 the world exists, 4 the server is running (--replace)."""
import argparse, glob, json, os, re, shutil, sys, time
try:
    import fcntl                      # (Linux: the image; not on a Windows PC, where only the tests run)
except ImportError:
    fcntl = None

SRV = os.environ.get("MPFEVER_SRV", "/data/srv")
RUN = os.environ.get("MPFEVER_RUN", "/data/run")
STEAM = os.environ.get("MPFEVER_STEAM_DIR", "/data/wine/drive_c/Program Files (x86)/Steam")
SESSION = os.environ.get("MPFEVER_SESSION_FILE", "/data/secrets/steam.json")
APPID = os.environ.get("MPFEVER_APPID", "3493540")

CLIMATES = ("temperate", "dry", "tropical", "subarctic")
SIZES = ("tiny", "small", "medium", "large", "very-large", "huge", "megalomaniac", "gigantomaniac")
FORMATS = ("square", "1:2", "1:3", "1:4", "1:5")
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 _.-]{0,63}$")
SEED_RE = re.compile(r"^[A-Za-z0-9 _.-]{1,40}$")
KEY_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_.]{0,63}$")


class Bad(Exception):
    def __init__(self, msg, code=2):
        super().__init__(msg)
        self.code = code


def pick(value, names, what):
    """A name of `names` or its 1-based number: the 1-based index the game keeps."""
    v = str(value).strip().lower()
    if v in names:
        return names.index(v) + 1
    if v.isdigit() and 1 <= int(v) <= len(names):
        return int(v)
    raise Bad("%s: %s (or 1-%d), not '%s'" % (what, ", ".join(names), len(names), value))


def level(value, what):
    if not str(value).isdigit() or not 1 <= int(value) <= 5:
        raise Bad("%s: a number from 1 to 5, not '%s'" % (what, value))
    return int(value)


def build(args, default_name=""):
    """The request's lines (key=value) of the parsed options, or Bad."""
    name = (args.name or default_name or "").strip()
    if not NAME_RE.match(name) or name.endswith("."):
        raise Bad("--name: letters, digits, space, _ . - (64 at most; give --name or set SRV_WORLD), not '%s'" % name)
    out = ["name=" + name]
    climate = (args.climate or "temperate").strip().lower()
    if climate not in CLIMATES:
        raise Bad("--climate: %s, not '%s'" % (", ".join(CLIMATES), args.climate))
    out.append("climate=" + climate)
    if args.size is not None:
        out.append("size=%d" % pick(args.size, SIZES, "--size"))
    if args.format is not None:
        out.append("format=%d" % pick(args.format, FORMATS, "--format"))
    if args.seed is not None:
        if not SEED_RE.match(args.seed):
            raise Bad("--seed: letters, digits, space, _ . - (40 at most), not '%s'" % args.seed)
        out.append("seed=" + args.seed)
    if args.year is not None:
        if not str(args.year).isdigit() or int(args.year) not in range(1900, 2021, 10):
            raise Bad("--year: 1900, 1910 ... 2020, not '%s'" % args.year)
        out.append("year=%s" % args.year)
    for opt, key in (("towns", "param.locations.towns.frequency"), ("industries", "param.locations.industry.initialIndustryDensity"),
                     ("mountains", "gen.mountains"), ("lakes", "gen.lakes"), ("rivers", "gen.water")):
        v = getattr(args, opt)
        if v is not None:
            out.append("%s=%d" % (key, level(v, "--" + opt)))
    if args.tutorial is not None:
        t = args.tutorial.strip().lower()
        if t not in ("on", "off"):
            raise Bad("--tutorial: on or off, not '%s'" % args.tutorial)
        out.append("tutorial=" + t)
    else:
        out.append("tutorial=off")
    for p in args.param or []:
        k, _, v = p.partition("=")
        if not KEY_RE.match(k) or not v.isdigit() or int(v) < 1:
            raise Bad("--param: KEY=N with the game's key and a 1-based index, not '%s'" % p)
        out.append("param.%s=%s" % (k, v))
    return name, out


def save_dir():
    """The server account's save folder, or None before the first sign-in (login)."""
    try:
        with open(SESSION) as f:
            account = int(json.load(f)["steamid"]) - 76561197960265728
    except (OSError, ValueError, KeyError):
        return None
    return os.path.join(STEAM, "userdata", str(account), APPID, "local", "save")


def server_running():
    """True while a server holds the data volume's instance lock (entrypoint.sh)."""
    if fcntl is None:
        return False
    try:
        fd = os.open(os.path.join(RUN, "instance.lock"), os.O_RDWR | os.O_CREAT)
    except OSError:
        return False
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        fcntl.flock(fd, fcntl.LOCK_UN)
        return False
    except OSError:
        return True
    finally:
        os.close(fd)


def pending(world, path=None):
    """True if the request file asks for `world` (entrypoint.sh: no savegame needed to start)."""
    try:
        with open(path or os.path.join(SRV, "newworld.txt")) as f:
            return ("name=" + world) in [l.strip() for l in f.read().splitlines()]
    except OSError:
        return False


def main(argv, out=sys.stdout, err=sys.stderr):
    ap = argparse.ArgumentParser(prog="new-world", add_help=True, description=__doc__.split("\n\n")[0], formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--name"); ap.add_argument("--climate"); ap.add_argument("--size"); ap.add_argument("--format")
    ap.add_argument("--seed"); ap.add_argument("--year"); ap.add_argument("--towns"); ap.add_argument("--industries")
    ap.add_argument("--mountains"); ap.add_argument("--lakes"); ap.add_argument("--rivers"); ap.add_argument("--tutorial")
    ap.add_argument("--param", action="append"); ap.add_argument("--replace", action="store_true"); ap.add_argument("--cancel", action="store_true")
    try:
        args = ap.parse_args(argv)
    except SystemExit as e:
        return 0 if e.code in (0, None) else 2
    request = os.path.join(SRV, "newworld.txt")
    if args.cancel:
        try:
            os.remove(request)
            print("the request is removed", file=out)
        except OSError:
            print("no request to remove", file=out)
        return 0
    try:
        name, lines = build(args, os.environ.get("WORLD", ""))
        saves = save_dir()
        existing = sorted(glob.glob(os.path.join(glob.escape(saves), glob.escape(name) + ".*"))) if saves else []
        if existing and not args.replace:
            raise Bad("the savegame '%s' exists already (%d file(s)): pick another --name, or --replace it with the server stopped" % (name, len(existing)), 3)
        if existing and server_running():
            raise Bad("--replace: the server is running: stop it first (docker compose down), then run this with `docker compose run --rm`", 4)
    except Bad as e:
        print("new-world: " + str(e), file=err)
        return e.code
    if existing:
        dest = os.path.join(SRV, "replaced-worlds", time.strftime("%Y%m%d-%H%M%S"))
        os.makedirs(dest, exist_ok=True)
        for f in existing:
            shutil.move(f, dest)
        print("the savegame '%s' is moved to %s" % (name, dest), file=out)
    os.makedirs(SRV, exist_ok=True)
    tmp = request + ".tmp"
    with open(tmp, "w") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(tmp, request)
    print("new world '%s' asked (%s)." % (name, ", ".join(l for l in lines if not l.startswith("name="))), file=out)
    print("Next: SRV_WORLD=%s in .env, then  docker compose up -d  (the map is generated at the start: a few minutes, the server restarts once, then it is open)." % name, file=out)
    return 0


if __name__ == "__main__":
    if len(sys.argv) > 2 and sys.argv[1] == "pending":
        sys.exit(0 if pending(sys.argv[2]) else 1)
    sys.exit(main(sys.argv[1:]))
