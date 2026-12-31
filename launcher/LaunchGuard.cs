using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Forms;
using static MPFever.L;

namespace MPFever
{
    /// <summary>(0.9.18, #683, the same start in #485 and #674) What is looked at right before the game is started by the player.
    /// Steam was not running: the game (its copy of Steam) started Steam and closed at once (code 53), Steam started it again by
    /// itself a moment later, without MPFever; the player, seeing nothing, started it again from MPFever, and of the two games the
    /// second stopped (0xC0000409). Now Steam is started first and waited for (a minute and a half at most, then the game is
    /// started as before), and a game already running is said before a second one is started: the player closes it, or starts
    /// anyway. Not in the tests, nor on a dedicated server. MPFEVER_STEAMFIRST=0 and MPFEVER_ONEGAME=0: started as before.</summary>
    static class LaunchGuard
    {
        /// <summary>Is Steam to be started first? Only for Steam's own copy of the game, on Windows (under Wine or Proton, Steam runs
        /// outside and is not seen).</summary>
        internal static bool StartSteamFirst(string platform, bool steamRunning, bool wine, string setting) =>
            setting != "0" && platform == "Steam" && !steamRunning && !wine;

        /// <summary>Is a game already running to be said before another is started?</summary>
        internal static bool AskFirst(int running, string setting) => setting != "0" && running > 0;

        internal static bool SteamRunning()
        {
            try { var p = Process.GetProcessesByName("steam"); foreach (var x in p) x.Dispose(); return p.Length > 0; } catch { return true; }
        }

        /// <summary>Steam started, then signed in: true once an account is active, false after `seconds`.</summary>
        internal static bool StartSteam(int seconds)
        {
            var dir = GameInstall.SteamPath();
            var exe = dir == null ? null : Path.Combine(dir, "steam.exe");
            if (exe == null || !File.Exists(exe)) return false;
            using (Process.Start(new ProcessStartInfo(exe, "-silent") { UseShellExecute = true, WorkingDirectory = dir })) { }
            // (a Steam that was killed leaves its last account as the active one: its process first, then a moment for it to reset that)
            var end = DateTime.UtcNow.AddSeconds(seconds);
            while (DateTime.UtcNow < end && !SteamRunning()) Thread.Sleep(250);
            Thread.Sleep(3000);
            while (DateTime.UtcNow < end)
            {
                if (GameInstall.ActiveSteamUser() != null) { Thread.Sleep(2000); return true; }
                Thread.Sleep(500);
            }
            return false;
        }
    }

    sealed partial class MainForm
    {
        bool steamStarting;

        /// <summary>The player's start of the game (the button, or by itself at MPFever's start), after the checks of LaunchGuard.</summary>
        void StartMenuModeChecked()
        {
            if (steamStarting) return;
            int running = Reporter.OtherGamesRunning(-1);
            if (LaunchGuard.AskFirst(running, Environment.GetEnvironmentVariable("MPFEVER_ONEGAME")))
            {
                Log.W("start: " + running + " Transport Fever 3 already running on this PC");
                var answer = DialogResult.Yes;
                try
                {
                    answer = MessageBox.Show(this, T("Transport Fever 3 tourne déjà sur ce PC. Fermez-le d'abord : lancé deux fois, il s'arrête souvent tout seul.\n\nLe lancer quand même une deuxième fois ?",
                        "Transport Fever 3 is already running on this PC. Close it first: started twice, it often stops by itself.\n\nStart it a second time anyway?"),
                        "MPFever", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
                }
                catch { }
                if (answer != DialogResult.Yes)
                {
                    waitingLaunch = true;
                    ShowLaunchControls();
                    Log.W(T("Le jeu n'est pas lancé une deuxième fois.", "The game is not started a second time."));
                    return;
                }
            }
            bool wine = GameInstall.UnderWine();
            if (!LaunchGuard.StartSteamFirst(GameInstall.PlatformOf(gameDir), LaunchGuard.SteamRunning(), wine, Environment.GetEnvironmentVariable("MPFEVER_STEAMFIRST")))
            {
                StartMenuMode();
                return;
            }
            steamStarting = true;
            installing = true;
            ShowLaunchControls();
            status.Text = T("Steam démarre, le jeu suivra…", "Steam is starting, the game follows…");
            Log.W(T("Steam n'est pas lancé : MPFever le lance d'abord, puis le jeu.", "Steam is not running: MPFever starts it first, then the game."));
            new Thread(() =>
            {
                bool ready = false;
                try { ready = LaunchGuard.StartSteam(90); } catch (Exception e) { Log.W("Steam: " + e.Message); }
                Log.W("start: Steam " + (ready ? "ready" : "not signed in after the wait") + ", the game is started");
                try
                {
                    BeginInvoke((Action)(() =>
                    {
                        steamStarting = false;
                        installing = false;
                        status.Text = T("Prêt.", "Ready.");
                        ShowLaunchControls();
                        StartMenuMode();
                    }));
                }
                catch { }
            }) { IsBackground = true, Name = "Steam first" }.Start();
        }
    }
}
