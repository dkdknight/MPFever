"""Checks of scripts/newworld.py (the request of `new-world`): the options become the lines the game's menu reads (mpfever_menu.lua, nwReadParams / nwBuild),
a wrong option is refused with a message, an existing savegame is protected, and the request is found by entrypoint.sh (`pending`)."""
import contextlib, io, json, os, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "scripts"))
import newworld
fcntl = newworld.fcntl


class Env(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.TemporaryDirectory()
        root = self.d.name
        self.old = (newworld.SRV, newworld.RUN, newworld.STEAM, newworld.SESSION)
        newworld.SRV, newworld.RUN = os.path.join(root, "srv"), os.path.join(root, "run")
        newworld.STEAM, newworld.SESSION = os.path.join(root, "steam"), os.path.join(root, "steam.json")
        os.makedirs(newworld.RUN)
        with open(newworld.SESSION, "w") as f:
            json.dump({"steamid": str(76561197960265728 + 42)}, f)
        self.saves = os.path.join(newworld.STEAM, "userdata", "42", newworld.APPID, "local", "save")
        os.makedirs(self.saves)
        os.environ.pop("WORLD", None)

    def tearDown(self):
        newworld.SRV, newworld.RUN, newworld.STEAM, newworld.SESSION = self.old
        os.environ.pop("WORLD", None)
        self.d.cleanup()

    def run_main(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        code = newworld.main(list(argv), out=out, err=err)
        return code, out.getvalue(), err.getvalue()

    def request(self):
        with open(os.path.join(newworld.SRV, "newworld.txt")) as f:
            return f.read().splitlines()


class Options(Env):
    def test_defaults_and_names(self):
        code, out, err = self.run_main("--name", "My World")
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.request(), ["name=My World", "climate=temperate", "tutorial=off"])
        self.assertIn("SRV_WORLD=My World", out)

    def test_every_option_becomes_a_line(self):
        code, _, _ = self.run_main("--name", "w1", "--climate", "Dry", "--size", "very-large", "--format", "1:3", "--seed", "abc123", "--year", "1980",
                                   "--towns", "4", "--industries", "2", "--mountains", "5", "--lakes", "1", "--rivers", "3", "--tutorial", "on", "--param", "advancedOptions.cargoIncome=4")
        self.assertEqual(code, 0)
        self.assertEqual(self.request(), ["name=w1", "climate=dry", "size=5", "format=3", "seed=abc123", "year=1980",
                                          "param.locations.towns.frequency=4", "param.locations.industry.initialIndustryDensity=2",
                                          "gen.mountains=5", "gen.lakes=1", "gen.water=3", "tutorial=on", "param.advancedOptions.cargoIncome=4"])

    def test_size_and_format_by_number(self):
        self.run_main("--name", "w", "--size", "8", "--format", "5")
        self.assertIn("size=8", self.request())
        self.assertIn("format=5", self.request())

    def test_name_from_srv_world(self):
        os.environ["WORLD"] = "fromenv"
        self.assertEqual(self.run_main()[0], 0)
        self.assertEqual(self.request()[0], "name=fromenv")

    def test_wrong_options_are_refused_and_write_nothing(self):
        for argv in (["--name", "../evil"], ["--name", "a/b"], ["--name", ".hidden"], ["--name", "ok", "--climate", "moon"], ["--name", "ok", "--size", "9"],
                     ["--name", "ok", "--size", "huge2"], ["--name", "ok", "--format", "6"], ["--name", "ok", "--year", "1955"], ["--name", "ok", "--year", "2030"],
                     ["--name", "ok", "--seed", "bad\nseed"], ["--name", "ok", "--seed", "x" * 41], ["--name", "ok", "--towns", "0"], ["--name", "ok", "--towns", "6"],
                     ["--name", "ok", "--tutorial", "maybe"], ["--name", "ok", "--param", "no-equals"], ["--name", "ok", "--param", "k=0"], ["--name", "ok", "--param", "bad key=2"],
                     []):
            code, _, err = self.run_main(*argv)
            self.assertEqual(code, 2, argv)
            self.assertIn("new-world:", err)
            self.assertFalse(os.path.exists(os.path.join(newworld.SRV, "newworld.txt")), argv)

    def test_unknown_option_is_refused(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.run_main("--name", "w", "--bogus")[0], 2)


class Existing(Env):
    def make_save(self, name="w"):
        for ext in ("sav", "sav.png"):
            with open(os.path.join(self.saves, "%s.%s" % (name, ext)), "w") as f:
                f.write("x")

    def test_existing_world_is_protected(self):
        self.make_save()
        code, _, err = self.run_main("--name", "w")
        self.assertEqual(code, 3)
        self.assertIn("exists already", err)
        self.assertFalse(os.path.exists(os.path.join(newworld.SRV, "newworld.txt")))

    def test_other_world_with_a_longer_name_does_not_count(self):
        self.make_save("w2")
        self.assertEqual(self.run_main("--name", "w")[0], 0)

    def test_replace_moves_the_save_when_the_server_is_stopped(self):
        self.make_save()
        code, out, _ = self.run_main("--name", "w", "--replace")
        self.assertEqual(code, 0)
        self.assertEqual(os.listdir(self.saves), [])
        moved = os.path.join(newworld.SRV, "replaced-worlds")
        self.assertEqual(len(os.listdir(os.path.join(moved, os.listdir(moved)[0]))), 2)
        self.assertIn("moved", out)

    @unittest.skipIf(fcntl is None, "flock: Linux only")
    def test_replace_is_refused_while_the_server_runs(self):
        self.make_save()
        fd = os.open(os.path.join(newworld.RUN, "instance.lock"), os.O_RDWR | os.O_CREAT)
        fcntl.flock(fd, fcntl.LOCK_EX)
        try:
            code, _, err = self.run_main("--name", "w", "--replace")
        finally:
            os.close(fd)
        self.assertEqual(code, 4)
        self.assertIn("running", err)
        self.assertTrue(os.path.exists(os.path.join(self.saves, "w.sav")))


class Pending(Env):
    def test_pending_and_cancel(self):
        self.assertFalse(newworld.pending("w"))
        self.run_main("--name", "w")
        self.assertTrue(newworld.pending("w"))
        self.assertFalse(newworld.pending("w2"))
        self.assertFalse(newworld.pending("W"))
        self.assertEqual(self.run_main("--cancel")[0], 0)
        self.assertFalse(newworld.pending("w"))

    def test_entrypoint_mode_checks_the_request_by_name(self):
        import subprocess
        self.run_main("--name", "w")
        env = dict(os.environ, MPFEVER_SRV=newworld.SRV)
        py = os.path.join(HERE, "..", "scripts", "newworld.py")
        self.assertEqual(subprocess.call([sys.executable, py, "pending", "w"], env=env), 0)
        self.assertEqual(subprocess.call([sys.executable, py, "pending", "other"], env=env), 1)


if __name__ == "__main__":
    unittest.main()
