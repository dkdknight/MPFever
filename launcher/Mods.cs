using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using static MPFever.L;

namespace MPFever
{
    /// <summary>The mods of a session's savegame: where each one is installed on this PC, which version (a fingerprint of
    /// its files), what it does (models only, game data changed at load, interface, or a script acting in the game) and
    /// how it goes with MPFever. The host sends its list to the players, whose launcher compares it with their own mods:
    /// a player with another version of a mod cannot load the host's game (it would never match it).
    ///
    /// Lists travel as "id|name|source|fingerprint|kind|personal|hub|size|res" entries joined by ";;" (res, 0.9.6: "1" when the
    /// mod holds things the host's world can use, see WorldResources; the menu's own list is
    /// "id|name|source|hub"; hub: the mod's number on its Mod Hub, mod.io or Steam Workshop, from which a player who lacks it
    /// installs it; size: its folder's size in MB on the host's PC, for a mod the host may send itself).
    ///
    /// Personal mods (0.5.0): a mod that only changes this player's interface (windows, overlays, styles: nothing that reaches
    /// the simulation, see Personal) may be active in one player's game and not in another's. The host's personal mods are
    /// left out of the other players' loads of its game, and each player's own are added to them (load_mods.txt, read by
    /// mpfever_auto.lua). A player may also take a mod for personal by hand (Forced: a warning says it can desynchronise the
    /// game), and turn off one found personal (Off).</summary>
    static class Mods
    {
        public const string Assets = "assets", Load = "load", Ui = "ui", Sim = "sim";

        /// <summary>What MPFever knows of a mod: "ok", "fixed" (made to work by MPFever), "caution" (untested script acting in the
        /// game), "bad" (known to break a session), with a short note.</summary>
        public sealed class Verdict { public string Level, Note; }

        // the mods seen in issue reports (see docs/MODS.md); the others are judged by what their files do
        static readonly Dictionary<string, Func<Verdict>> Known = new Dictionary<string, Func<Verdict>>
        {
            ["tpf3mp_1"] = () => new Verdict { Level = "bad", Note = T("Autre mod multijoueur : il modifie les mêmes choses que MPFever. Désactivez-le.", "Another multiplayer mod: it changes the same things as MPFever. Turn it off.") },
            ["auto_line_namer_1"] = () => new Verdict { Level = "fixed", Note = T("Les noms donnés par le jeu de l'hôte s'appliquent partout (0.4.0).", "The names given by the host's game apply everywhere (0.4.0).") },
            ["zhenya_auto_color_lines"] = () => new Verdict { Level = "fixed", Note = T("Les couleurs données par le jeu de l'hôte s'appliquent partout (0.4.0).", "The colours given by the host's game apply everywhere (0.4.0).") },
            ["zhenya_auto_assign_terminals"] = () => new Verdict { Level = "fixed", Note = T("Les quais choisis par le jeu de l'hôte s'appliquent partout (0.4.0).", "The platforms chosen by the host's game apply everywhere (0.4.0).") },
            // (0.6.7) Real Track Cant builds its cant pieces by script on every game: each game ships them as a player's builds, the
            // constructions then differ (393 against 469 in the session of 2026-11-01 02:20) and the host's game reloads (#96).
            // (0.7.0) Those builds come from its interface, by itself after a load: one game sends them now (mpfever_modauto.lua)
            ["devers_1"] = () => new Verdict { Level = "caution", Note = T("Ses constructions automatiques ne partent plus que d'un jeu (0.7.0) : à confirmer en partie.", "Its automatic builds now go from one game only (0.7.0): to confirm in a session.") },
            // (0.6.7) the game's own "No costs": nothing is charged, MPFever books no refund difference then (REFUND.freeBuilds)
            ["urbangames_no_costs_1"] = () => new Verdict { Level = "fixed", Note = T("Constructions gratuites : MPFever ne corrige plus leur prix entre les jeux (0.6.7).", "Free building: MPFever no longer evens out its price between the games (0.6.7).") },
            // (0.7.7) the signals a mod's script adds (a script's edge objects) were refused on every game from 0.7.1 to 0.7.6: rebuilt now
            // (C.scriptEdgeObjects); the same for the other mods that put up signals or stops by script
            ["auto_signals_1"] = () => new Verdict { Level = "fixed", Note = T("Ses signaux ajoutés sont construits sur chaque jeu (0.7.8) ; un signal gardé par une nouvelle voie ne fait plus planter les autres jeux (0.8.17, #399).", "Its added signals are built on every game (0.7.8); a signal kept by a new track piece no longer crashes the other games (0.8.17, #399).") },
            // (0.8.17, #400) its light rail stations built with a tram street: the tool's proposal with the engine's conversion
            ["mrnickert_ultimate_metro"] = () => new Verdict { Level = "fixed", Note = T("Ses gares posées avec une rue de tram sont rejouées comme les gares du jeu (0.8.17, #400).", "Its stations built with a tram street are replayed as the game's own stations (0.8.17, #400).") },
            // (0.8.17, #394) Town Transit Planner: its street pieces of a pause one after the other
            ["miib_city_bus_lines"] = () => new Verdict { Level = "fixed", Note = T("En pause, ses tronçons remplacés l'un après l'autre sont tous construits (0.8.17, #394).", "In a pause, its street pieces replaced one after the other are all built (0.8.17, #394).") },
            ["advanced_station_builder"] = () => new Verdict { Level = "fixed", Note = T("Ses gares sont envoyées à chaque jeu (0.7.2), ses signaux construits sur chaque jeu (0.7.8).", "Its stations are sent to every game (0.7.2), its signals built on every game (0.7.8).") },
            // (0.7.7) #133: each of these stations, placed once, was refused on the two other games and rebuilt there otherwise (two
            // reloads). Their construction scripts draw nothing at random (read 2026-11-08): the station and the streets the tool
            // attaches to it are replayed otherwise. (0.8.18) Both seen working in a player's sessions (flubixx, Discord #help,
            // 2026-11-17, 0.8.16/0.8.17)
            ["gct_tramschleife"] = () => new Verdict { Level = "ok", Note = T("Vu en marche dans les parties d'un joueur (0.8.17 ; une station refusée une fois en 0.7.7, #133).", "Seen working in a player's sessions (0.8.17; a station refused once in 0.7.7, #133).") },
            ["gct_bogenbahnhof"] = () => new Verdict { Level = "ok", Note = T("Vu en marche dans les parties d'un joueur (0.8.17 ; une station refusée une fois en 0.7.7, #133).", "Seen working in a player's sessions (0.8.17; a station refused once in 0.7.7, #133).") },
            ["advanced_track_patterns"] = () => new Verdict { Level = "fixed", Note = T("Ses signaux construits par script sont construits sur chaque jeu (0.7.8).", "Its signals built by script are built on every game (0.7.8).") },
            // (0.7.15) a player's wish list (Elias, Discord, 2026-11-09), scripts read (docs/MODS.md)
            ["hohenzollern_bridge"] = () => new Verdict { Level = "fixed", Note = T("Le nettoyage d'un pont démoli ne part plus que d'un jeu (0.7.15).", "The clean-up of a bulldozed bridge now goes from one game only (0.7.15).") },
            ["sushiflux_betterpriority"] = () => new Verdict { Level = "caution", Note = T("Ses décisions automatiques ne partent plus que d'un jeu (0.7.15) : à vérifier en partie.", "Its automatic decisions now go from one game only (0.7.15): to check in a session.") },
            ["jm_german_trafficlights"] = () => new Verdict { Level = "caution", Note = T("Découpe ses ensembles au rythme des pas (0.7.15) : à vérifier en partie.", "Splits its presets at the steps' pace (0.7.15): to check in a session.") },
            // (0.8.6, #276 and Elias's reports: its scripts read, docs/MODS.md) its clean-up paced by the PC's clock made the same
            // (MPFEVER_SIGNALECLOCK), its camera the host's (mpfever_modauto.lua)
            ["tf3_signale_de_1"] = () => new Verdict { Level = "caution", Note = T("Jamais en mod personnel. Freine les trains près de la caméra de l'hôte ; réglage « Einfach / Simple » conseillé en multijoueur (0.8.6).", "Never as a personal mod. Brakes the trains near the host's camera; its « Einfach / Simple » setting is advised in multiplayer (0.8.6).") },
            ["jm_german_railroadcrossings"] = () => new Verdict { Level = "caution", Note = T("Risqué : crée ses objets à des moments propres à chaque jeu (resyncs possibles).", "Risky: makes its objects at moments of each game's own (resyncs likely).") },
            ["jm_signal_builder"] = () => new Verdict { Level = "caution", Note = T("Risqué : crée ses objets selon l'horloge du PC (resyncs possibles).", "Risky: makes its objects by the PC's clock (resyncs likely).") },
            // (0.9.14, #665 #674 #675 #692) a street or track a mod's script builds with new junctions does not go through in a
            // session (754 of the 755 seen in the stored reports refused), and on the game's build 40464 the first such build of
            // a game stopped it four times (street_util::CreateShapes: #651, #665, #674, #675): Parallel Tracks (#674), Better
            // Road Tools' track tools (#675), Organic Towns' town streets (#665), whose sessions also resynchronise often (#692:
            // 12 times in 2 h). Said in the lobby until this is fixed. These verdicts win over the lists below, where Parallel
            // Tracks ("script read") and Organic Towns ("made compatible in 0.7.0") stay as what their scripts' reading gave
            ["parallel_tracks_1"] = () => new Verdict { Level = "caution", Note = T("Risqué : ses constructions ne passent en session que depuis la 0.9.14, et c'est encore récent (#674, #675).", "Risky: its builds go through in a session only since 0.9.14, and that is still new (#674, #675).") },
            ["mt_road_builder"] = () => new Verdict { Level = "caution", Note = T("Risqué : ses constructions ne passent en session que depuis la 0.9.14, et c'est encore récent (#674, #675).", "Risky: its builds go through in a session only since 0.9.14, and that is still new (#674, #675).") },
            ["square_organic_towns"] = () => new Verdict { Level = "caution", Note = T("Risqué : provoque des resynchronisations fréquentes en session ; ses rues de ville n'y sont construites que depuis la 0.9.14, et c'est encore récent (#665, #692).", "Risky: causes frequent resynchronisations in a session; its town streets are built there only since 0.9.14, and that is still new (#665, #692).") },
        };

        // (0.7.0) the 83 most downloaded script mods of mod.io, read one by one (docs/MODS.md): those that work as they are, and
        // those made to work by 0.7.0 (their interface's automatic commands sent by one game only, see mpfever_modauto.lua)
        static readonly string[] CheckedOk =
        {
            "parallel_tracks_1", "parallel_roads_1", "automatic_signal_spacing", "automatic_station_throat", "auto_bridges_1",
            "express_local_stations_1", "ethan_track_connector", "celmi_timetables", "tcoleman_financial_statements_1",
            "keinschlechterruf", "budok_stop_capacity_tf3_1", "hary_export_hub", "dgbooth_supply_chain_manager_1", "spy_industry_evolution",
            "maksymenkoml_roadform_1", "move_it", "move_it_probe_overpass", "undo_tf3_test", "road_station_expander",
            "local_underground_cargo_stop", "industry_tram_access_1", "deadeye_tpf3_bus_bay", "bus_loops_1", "miib_city_bus_lines",
            "mz_gleisset3", "cmf_bb27000_base_pack_1", "tpf3_grab_bb60000_1", "tpf3_Grab_SignalFR_Mod_1", "zhenya_easy_terminal_assignment",
            "jansc_fehlerstellen", "train_horns_1", "square_better_minimap", "build_anyway_1", "zhenya_doubleclick_to_edit",
            // (0.7.15, Elias's wish list)
            "bostrab_signals", "db_class_430_neu", "mrnickert_ultimate_metro",
            // (0.8.6: scripts read, Import Hub and Era Industries: Oil Platform)
            "hary_goods_complex", "era_oil_platform",
        };
        static readonly string[] FixedHostNames = { "visual_auto_namer", "gameburrow_destinationdisplays" };
        static readonly string[] Fixed0613 =
        {
            "line_role_renamer", "modern_bus_shelter", "kamil_street_lights_1", "sydney_harbour_bridge", "zhenya_optimized_traffic_lights",
            "square_smart_lanes", "epod_pay_your_tolls_tf3_1", "epod_pyt_mega_warehouse_1", "blueprint_demo", "just_more_weather_1",
            "square_organic_towns", "gabri_cargo_catchment_1", "advanced_station_editor", "john_cargo_station_drag",
        };
        static readonly string[] ToCheck = { "stombor_zoning", "hugedragonyk_uep3_b07_shopping_mall_and_auto_dealership_1", "stardorn_industry_upgrades",
            // (0.9.15, #700: it drives the trains' speed from its script: from the host's game now, seen in tests with a stand-in only)
            "signalisation_francaiseplus" };

        static Verdict Checked(string id)
        {
            if (CheckedOk.Contains(id)) return new Verdict { Level = "ok", Note = T("Script lu : rien qui désynchronise.", "Script read: nothing that desynchronises.") };
            if (FixedHostNames.Contains(id)) return new Verdict { Level = "fixed", Note = T("Les noms donnés par le jeu de l'hôte s'appliquent partout (0.4.0).", "The names given by the host's game apply everywhere (0.4.0).") };
            if (Fixed0613.Contains(id)) return new Verdict { Level = "fixed", Note = T("Ce qu'il envoie tout seul ne part plus que d'un jeu (0.7.0) : à confirmer en partie.", "What it sends by itself now goes from one game only (0.7.0): to confirm in a session.") };
            if (ToCheck.Contains(id)) return new Verdict { Level = "caution", Note = T("Script lu : un point reste à vérifier en partie (voir MODS.md).", "Script read: one point is still to check in a session (see MODS.md).") };
            return null;
        }

        /// <summary>(0.6.7) A mod of this PC only, published on no Mod Hub (the game's origins "StagingArea", "Local", "User"...):
        /// only the host can send it.</summary>
        public static bool LocalSource(string source) => Regex.IsMatch(source ?? "", "staging|local|user", RegexOptions.IgnoreCase);

        // ---- (0.6.9) the game's DLCs
        // The DLCs (the Deluxe edition's upgrade pack, the pre-order pack) activate themselves in every game of the PC that owns
        // them: their animals, people, vehicles and landmarks are in its world and not in the world of a player without them, so
        // the two games make other entities, then the vehicles' and the lines' ids, the vehicles and the towns go apart (the
        // reports of AMD and keviK, 2026-11-02: keviK with both packs, AMD with none, 7 reloads). The lobby says so.

        /// <summary>The DLCs installed with the game on this PC (the folders of the game's "dlcs" with a mod.json), sorted, comma
        /// separated; "none" when there is none, "" when the game's folder is not found. MPFEVER_DLCS: a list given instead (tests).</summary>
        public static string InstalledDlcs()
        {
            var forced = Environment.GetEnvironmentVariable("MPFEVER_DLCS");
            if (forced != null) return forced.Trim() == "" ? "none" : string.Join(",", forced.Split(',').Select(x => x.Trim()).Where(x => x != "").OrderBy(x => x, StringComparer.OrdinalIgnoreCase));
            try
            {
                var g = GameInstall.FindGameDir();
                if (g == null) return "";
                var d = Path.Combine(g, "dlcs");
                if (!Directory.Exists(d)) return "none";
                var ids = Directory.GetDirectories(d).Where(x => File.Exists(Path.Combine(x, "mod.json"))).Select(x => Path.GetFileName(x))
                    .OrderBy(x => x, StringComparer.OrdinalIgnoreCase).ToList();
                return ids.Count == 0 ? "none" : string.Join(",", ids);
            }
            catch { return ""; }
        }

        /// <summary>(0.7.0) The DLCs a game uses: those of its savegame's mods (a "described" list, see Describe: the entries whose
        /// source is "DLC"; the host can switch one off in the savegame's mods when it loads it), "none" when it uses none; null
        /// when the savegame's mods are not known (the host's installed DLCs are said then, see SessionDlcs in MainForm).</summary>
        public static string SaveDlcs(string described, bool known)
        {
            if (!known) return null;
            var ids = Parse(described).Where(e => e.Source.Equals("DLC", StringComparison.OrdinalIgnoreCase)).Select(e => e.Id)
                .Distinct(StringComparer.OrdinalIgnoreCase).OrderBy(x => x, StringComparer.OrdinalIgnoreCase).ToList();
            return ids.Count == 0 ? "none" : string.Join(",", ids);
        }

        /// <summary>(0.7.7) The DLCs of a savegame ("a,b" or "none", SaveDlcs) that some game of the session lacks: those not in every
        /// known list (a list "" is an older MPFever or an unknown one: skipped; "none": no DLC).</summary>
        internal static List<string> DlcOff(string saveDlcs, IEnumerable<string> lists)
        {
            var save = DlcIds(saveDlcs);
            var known = (lists ?? new string[0]).Where(l => !string.IsNullOrEmpty(l)).Select(DlcIds).ToList();
            return save.Where(d => known.Any(l => !l.Contains(d, StringComparer.OrdinalIgnoreCase))).ToList();
        }

        /// <summary>(0.7.7) Whether a DLC list names this DLC.</summary>
        internal static bool DlcIn(string list, string id) => DlcIds(list).Contains(id, StringComparer.OrdinalIgnoreCase);

        /// <summary>(0.7.7) A DLC list without these ("none" when nothing is left).</summary>
        internal static string DlcMinus(string list, IEnumerable<string> off)
        {
            if (string.IsNullOrEmpty(list) || list == "none") return list;
            var o = new HashSet<string>(off ?? new string[0], StringComparer.OrdinalIgnoreCase);
            var left = DlcIds(list).Where(x => !o.Contains(x)).ToList();
            return left.Count == 0 ? "none" : string.Join(",", left);
        }

        static List<string> DlcIds(string list) =>
            string.IsNullOrEmpty(list) || list == "none" ? new List<string>() : list.Split(',').Select(x => x.Trim()).Where(x => x != "").ToList();

        /// <summary>A DLC's name for the players.</summary>
        public static string DlcName(string id)
        {
            if (id.IndexOf("deluxe", StringComparison.OrdinalIgnoreCase) >= 0) return T("pack Deluxe", "Deluxe pack");
            if (id.IndexOf("preorder", StringComparison.OrdinalIgnoreCase) >= 0) return T("bonus de précommande", "pre-order pack");
            return id;
        }

        /// <summary>(0.7.0) Where a player gets a DLC: the Steam store page of the Deluxe upgrade (app 3979620), else the game's
        /// own page (3493540: the pre-order pack is not sold on its own; the page lists what is).</summary>
        public static string DlcStoreUrl(string id) =>
            (id ?? "").IndexOf("deluxe", StringComparison.OrdinalIgnoreCase) >= 0 ? "steam://store/3979620" : "steam://store/3493540";

        /// <summary>(0.7.0) What the host and the players can do when their DLCs differ (the user's choice, 2026-11-05: no second
        /// press of « Start the game » any more, the advice instead).</summary>
        public static string DlcAdvice() => T(
            " Pour l'éviter, l'hôte peut désactiver ces DLC dans les mods de la sauvegarde (au chargement de la partie), ou les joueurs peuvent acquérir les DLC qui leur manquent. La partie peut tout de même être lancée, mais des désynchronisations peuvent se produire.",
            " To avoid it, the host can switch these DLCs off in the savegame's mods (when loading the game), or the players can get the DLCs they lack. The game can still be started, but desynchronisations may happen.");

        /// <summary>What differs between two DLC lists (InstalledDlcs): the names of those only in the first, those only in the
        /// second. Nothing when either list is unknown ("": an older MPFever, or no game folder).</summary>
        public static (List<string> OnlyA, List<string> OnlyB) DlcDiff(string a, string b)
        {
            var none = (new List<string>(), new List<string>());
            if (string.IsNullOrEmpty(a) || string.IsNullOrEmpty(b)) return none;
            List<string> Of(string s) => s == "none" ? new List<string>() : s.Split(',').Select(x => x.Trim()).Where(x => x != "").ToList();
            var la = Of(a); var lb = Of(b);
            return (la.Where(x => !lb.Contains(x, StringComparer.OrdinalIgnoreCase)).Select(DlcName).ToList(),
                    lb.Where(x => !la.Contains(x, StringComparer.OrdinalIgnoreCase)).Select(DlcName).ToList());
        }

        /// <summary>The warning for a player whose DLCs are not the host's (DlcDiff of the host's list and the player's), "" when
        /// they are the same.</summary>
        public static string DlcWarning(string player, string hostList, string playerList)
        {
            var (hostOnly, playerOnly) = DlcDiff(hostList, playerList);
            // (0.7.7: a DLC installed and not used by the game does nothing; one the game uses and a player lacks is switched off
            // for the session, see MainForm.ApplyDlcOff: said then, not here. MPFEVER_DLCSESSION=0: warned as before)
            if (Environment.GetEnvironmentVariable("MPFEVER_DLCSESSION") != "0") { playerOnly = new List<string>(); hostOnly = new List<string>(); }
            if (hostOnly.Count == 0 && playerOnly.Count == 0) return "";
            var parts = new List<string>();
            if (playerOnly.Count > 0) parts.Add(F("{0} a {1}, pas la partie de l'hôte", "{0} has the {1}, the host's game does not", player, string.Join(", ", playerOnly)));
            if (hostOnly.Count > 0) parts.Add(F("la partie de l'hôte utilise {1}, {0} ne l'a pas", "the host's game uses the {1}, {0} does not have it", player, string.Join(", ", hostOnly)));
            return string.Join(T(" ; ", "; "), parts);
        }

        /// <summary>(0.7.0) The DLCs of a host's game and of this PC for the menu's list, "id|name|state|store;..." in the host's
        /// order then this PC's: state "both" (alike), "host" (the host's game uses it, this PC lacks it: to get, the store page) or
        /// "mine" (this PC has it, the host's game does not). "" when either list is unknown or neither has any.</summary>
        public static string DlcListView(string hostList, string mine)
        {
            if (string.IsNullOrEmpty(hostList) || string.IsNullOrEmpty(mine)) return "";
            List<string> Of(string s) => s == "none" ? new List<string>() : s.Split(',').Select(x => x.Trim()).Where(x => x != "").ToList();
            var h = Of(hostList); var m = Of(mine);
            var rows = new List<string>();
            foreach (var id in h.Concat(m.Where(x => !h.Contains(x, StringComparer.OrdinalIgnoreCase))))
            {
                bool inH = h.Contains(id, StringComparer.OrdinalIgnoreCase), inM = m.Contains(id, StringComparer.OrdinalIgnoreCase);
                rows.Add(string.Join("|", Clean(id), Clean(DlcName(id)), inH && inM ? "both" : inH ? "host" : "mine", DlcStoreUrl(id)));
            }
            return string.Join(";", rows);
        }

        /// <summary>(0.7.0) The whole warning from the differences of each player (DlcWarning), the advice once: "" when none.</summary>
        public static string DlcWarningText(IEnumerable<string> differences)
        {
            var d = (differences ?? Enumerable.Empty<string>()).Where(x => !string.IsNullOrEmpty(x)).ToList();
            if (d.Count == 0) return "";
            return T("DLC différents : ", "Different DLCs: ") + string.Join(T(" ; ", "; "), d) + T(". Des désynchronisations sont possibles.", ". Desynchronisations may happen.") + DlcAdvice();
        }

        public static Verdict Judge(string id, string kind, bool usesApi = false)
        {
            if (id != null && Known.TryGetValue(id, out var k)) return k();
            // (0.8.17) a script mod that asks MPFever itself (its public API, docs/MOD-API.md): made by its author for MPFever
            if (usesApi && (kind == Sim || kind == Ui) && Environment.GetEnvironmentVariable("MPFEVER_MODAPI") != "0")
                return new Verdict { Level = "ok", Note = T("Fait pour MPFever : il utilise son API pour les mods.", "Made for MPFever: it uses its mod API.") };
            var c = id != null ? Checked(id) : null;
            if (c != null) return c;
            if (kind == Sim) return new Verdict { Level = "caution", Note = T("Script qui agit sur la partie : pas encore testé avec MPFever.", "Script acting on the game: not tested with MPFever yet.") };
            return new Verdict { Level = "ok", Note = "" };
        }

        // ---- where the mods are installed

        static Dictionary<string, string> dirs;
        static DateTime dirsAt;
        static readonly Regex ModIdRx = new Regex("\"modId\"\\s*:\\s*\"([^\"]+)\"");

        /// <summary>(0.7.12, #159: Domenik 2026-11-08) A mod's own id: the "modId" at the top level of its mod.json. The first
        /// "modId" of the file was taken, and a mod that needs another one names that one first, in its "dependencies" (BR189,
        /// LGNS and the other ModWerkstatt mods: "mw_basis"). MPFever took BR189's folder for ModWerkstatt's Base Mod: "installed
        /// twice", "not the same version as the host" for a mod that was the same, and BR189 itself not found. Null when there is
        /// none. MPFEVER_MODIDTOP=0: the first "modId" of the file, as before.</summary>
        internal static string TopModId(string json)
        {
            if (json == null) return null;
            if (Environment.GetEnvironmentVariable("MPFEVER_MODIDTOP") == "0")
            {
                var m0 = ModIdRx.Match(json);
                return m0.Success ? m0.Groups[1].Value : null;
            }
            int depth = 0;
            for (int i = 0; i < json.Length; i++)
            {
                char c = json[i];
                if (c == '"')
                {
                    int end = JsonStrEnd(json, i);
                    if (end < 0) return null;
                    if (depth == 1 && end - i - 1 == 5 && string.CompareOrdinal(json, i + 1, "modId", 0, 5) == 0)
                    {
                        int j = end + 1;
                        while (j < json.Length && char.IsWhiteSpace(json[j])) j++;
                        if (j < json.Length && json[j] == ':')
                        {
                            j++;
                            while (j < json.Length && char.IsWhiteSpace(json[j])) j++;
                            if (j < json.Length && json[j] == '"')
                            {
                                int e2 = JsonStrEnd(json, j);
                                if (e2 > j + 1) return json.Substring(j + 1, e2 - j - 1);
                            }
                        }
                    }
                    i = end;
                }
                else if (c == '{' || c == '[') depth++;
                else if (c == '}' || c == ']') depth--;
            }
            return null;
        }

        // the closing quote of the JSON string that opens at q, or -1
        static int JsonStrEnd(string s, int q)
        {
            for (int k = q + 1; k < s.Length; k++)
            {
                if (s[k] == '\\') { k++; continue; }
                if (s[k] == '"') return k;
            }
            return -1;
        }

        /// <summary>The folder of an installed mod (mod.io, Steam Workshop, this player's own mods, the game's), or null.</summary>
        public static string Dir(string id)
        {
            lock (Known)
            {
                if (dirs == null || (DateTime.UtcNow - dirsAt).TotalSeconds > 30) { dirs = Scan(); dirsAt = DateTime.UtcNow; }
                return id != null && dirs.TryGetValue(id, out var d) ? d : null;
            }
        }

        /// <summary>(a Docker server, MPFEVER_MODSTORE) The folder that keeps each mod.io mod of the server in its full version (the game runs from a copy without what a server never uses).
        /// "" when this PC keeps none: then nothing of the Mod Hub is ever sent.</summary>
        public static string Store => (Environment.GetEnvironmentVariable("MPFEVER_MODSTORE") ?? "").Trim();

        static Dictionary<string, string> storeDirs; static DateTime storeAt;
        static readonly Regex NoteName = new Regex("\"name\"\\s*:\\s*\"([^\"]+)\"");

        /// <summary>The full copy of a mod in the store (its folder holds a .modio.json that names the mod), or null.</summary>
        public static string StoreDir(string id)
        {
            if (Store == "" || !Directory.Exists(Store)) return null;
            lock (Known)
            {
                if (storeDirs == null || (DateTime.UtcNow - storeAt).TotalSeconds > 30)
                {
                    var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    try
                    {
                        foreach (var d in Directory.GetDirectories(Store))
                        {
                            try
                            {
                                var m = NoteName.Match(File.ReadAllText(Path.Combine(d, ".modio.json")));
                                if (m.Success) map[m.Groups[1].Value] = d;
                            }
                            catch { }
                        }
                    }
                    catch { }
                    storeDirs = map; storeAt = DateTime.UtcNow;
                }
                return id != null && storeDirs.TryGetValue(id, out var v) ? v : null;
            }
        }

        /// <summary>A mod's folder zipped for a player: the files as they are, without the store's own note (.modio.json), so the player's copy is the published one.</summary>
        public static void ZipFolder(string dir, string zipPath)
        {
            using (var z = ZipFile.Open(zipPath, ZipArchiveMode.Create))
                foreach (var f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
                {
                    var rel = f.Substring(dir.Length).TrimStart('\\', '/').Replace('\\', '/');
                    if (rel == ".modio.json") continue;
                    z.CreateEntryFromFile(f, rel, CompressionLevel.Optimal);
                }
        }
        /// <summary>(0.9.8, #557: JanBl joined a game of 93 mods; the game's Mod Hub downloaded the missing ones while his game ran
        /// (the join review installs them by itself), his next join loaded the host's game with them, and the game stopped:
        /// "ProgramManager: Couldn't find program", just_more_weather_1::/rendering/programs/color.prog. A mod installed while the
        /// game runs is half there: its rendering programs, read once at the game's start, are not.) The mods found when this
        /// launcher last started the game: a mod of the host's game found now but not then needs a restart of the game before
        /// that game is loaded here (Compare: "restartnew"; MainForm.RestartForNewMods restarts it and joins again).
        /// MPFEVER_NEWMODRESTART=0: not looked at, as before</summary>
        static HashSet<string> atLaunch;
        public static bool NewModRestartOn() => Environment.GetEnvironmentVariable("MPFEVER_NEWMODRESTART") != "0";
        public static void NoteLaunch()
        {
            if (!NewModRestartOn()) { atLaunch = null; return; }
            try
            {
                lock (Known)
                {
                    dirs = Scan(); dirsAt = DateTime.UtcNow;
                    atLaunch = new HashSet<string>(dirs.Keys, StringComparer.OrdinalIgnoreCase);
                }
            }
            catch { atLaunch = null; }
        }
        /// <summary>(0.9.8, #557) A mod found here now that was not when the game started (installed while it ran).</summary>
        public static bool NewSinceLaunch(string id)
        {
            var a = atLaunch;
            return NewModRestartOn() && a != null && id != null && !a.Contains(id) && Dir(id) != null;
        }
        /// <summary>(selftest) where the mods are, instead of the game's folders</summary>
        internal static Dictionary<string, string> TestDirs;

        /// <summary>The installed mods are looked for again at the next question (a mod was just installed).</summary>
        public static void Rescan() { lock (Known) dirs = null; }

        /// <summary>The folders of this player's own mods under the game's "local" folder: mods, and staging_area (0.6.7).</summary>
        public static List<string> LocalRoots(string local)
        {
            var r = new List<string> { Path.Combine(local, "mods") };
            if (Environment.GetEnvironmentVariable("MPFEVER_NOSTAGING") != "1") r.Add(Path.Combine(local, "staging_area"));
            return r;
        }

        /// <summary>(0.7.6, MODIOROOT) The folders mod.io keeps this game's Mod Hub mods in, in the order the game's mod.io SDK
        /// takes them: a user's settings (%LOCALAPPDATA%\mod.io\10640\&lt;user&gt;\user.json), then mod.io's own
        /// (%LOCALAPPDATA%\mod.io\globalsettings.json), each when its "RootLocalStoragePath" names an absolute folder, then the
        /// default (%PUBLIC%\mod.io). mod.io's support tells players to move their mods to another drive that way; MPFever looked
        /// in the default folder only, so the mods of such a player were "not installed" (as TPF3-MP found, 1.5.0). Only that
        /// key is read (a user.json also holds the user's mod.io login). old (MPFEVER_MODIOROOT=0): the default only, as before.</summary>
        internal static List<string> ModioStorages(string localAppData, string pub, bool old)
        {
            var r = new List<string>();
            void Add(string p) { if (p != null && !r.Any(x => string.Equals(x.TrimEnd('\\', '/'), p.TrimEnd('\\', '/'), StringComparison.OrdinalIgnoreCase))) r.Add(p); }
            if (!old && !string.IsNullOrEmpty(localAppData))
            {
                try
                {
                    var users = Path.Combine(localAppData, "mod.io", "10640");
                    if (Directory.Exists(users))
                        foreach (var u in Directory.GetDirectories(users).Select(d => Path.Combine(d, "user.json")).Where(File.Exists).OrderBy(x => x, StringComparer.OrdinalIgnoreCase))
                            Add(ModioStoragePath(u));
                }
                catch { }
                Add(ModioStoragePath(Path.Combine(localAppData, "mod.io", "globalsettings.json")));
            }
            Add(Path.Combine(pub ?? @"C:\Users\Public", "mod.io"));
            return r;
        }

        static readonly Regex StorageRx = new Regex("\"RootLocalStoragePath\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");

        /// <summary>(0.7.6) The absolute folder a mod.io settings file names in "RootLocalStoragePath", or null (no file, no key,
        /// an empty or relative one: it moves nothing).</summary>
        internal static string ModioStoragePath(string file)
        {
            try
            {
                if (!File.Exists(file)) return null;
                var m = StorageRx.Match(File.ReadAllText(file));
                if (!m.Success) return null;
                var v = Regex.Replace(m.Groups[1].Value, @"\\(.)", x => x.Groups[1].Value == "n" ? "\n" : x.Groups[1].Value == "t" ? "\t" : x.Groups[1].Value).Trim();
                if (v == "" || !Path.IsPathRooted(v) || v.StartsWith("\\") && !v.StartsWith("\\\\")) return null;
                return v;
            }
            catch { return null; }
        }

        static Dictionary<string, string> Scan()
        {
            if (TestDirs != null) return new Dictionary<string, string>(TestDirs, StringComparer.OrdinalIgnoreCase);
            var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var roots = new List<string>();
            // (0.7.7) the player's own mods (local\mods, local\staging_area) first, as the game takes them: a mod installed twice,
            // there and from the Mod Hub, runs from the local copy ("Multiple (2) mods with same id found ..., the one from
            // .../local/mods/... has been selected"), and MPFever compared the Mod Hub's. The user's PC ran an older Industry
            // Evolution (9 files apart) against the server's for a whole evening, with no warning. MPFEVER_MODLOCALFIRST=0: after
            // the Mod Hub's, as before
            var local = new List<string>();
            // (0.6.7) and the mods being made there, not published (the game's "StagingArea" origin: local\staging_area): the host's
            // own launcher did not find them, so it never offered them to a player who lacked them (session of 2026-11-01, three
            // SNCB I11 mods; the player's game refused the host's savegame twice). MPFEVER_NOSTAGING=1: not searched, as before
            try { foreach (var s in GameInstall.SaveDirs()) local.AddRange(LocalRoots(Path.GetDirectoryName(s))); } catch { }
            bool localFirst = Environment.GetEnvironmentVariable("MPFEVER_MODLOCALFIRST") != "0";
            if (localFirst) roots.AddRange(local);
            try
            {
                var pub = Environment.GetEnvironmentVariable("PUBLIC") ?? @"C:\Users\Public";
                var lad = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                foreach (var modio in ModioStorages(lad, pub, Environment.GetEnvironmentVariable("MPFEVER_MODIOROOT") == "0"))
                    try { if (Directory.Exists(modio)) foreach (var g in Directory.GetDirectories(modio)) roots.Add(Path.Combine(g, "mods")); } catch { }
            }
            catch { }
            if (!localFirst) roots.AddRange(local);
            var allCopies = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);
            // ((0.9.14, #668) the mods a player put into the game's own mods folder, see GameCopy)
            var inGame = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            string gameMods = null;
            try { foreach (var lib in GameInstall.SteamLibraries()) roots.Add(Path.Combine(lib, "steamapps", "workshop", "content", GameInstall.AppId)); } catch { }
            try { var g = GameInstall.FindGameDir(); if (g != null) { gameMods = Path.Combine(g, "mods"); roots.Add(gameMods); roots.Add(Path.Combine(g, "mods", "release")); } } catch { }
            foreach (var root in roots)
            {
                try
                {
                    if (!Directory.Exists(root)) continue;
                    foreach (var d in Directory.GetDirectories(root))
                    {
                        string id = null;
                        try
                        {
                            var mj = Path.Combine(d, "mod.json");
                            if (File.Exists(mj)) id = TopModId(File.ReadAllText(mj));
                        }
                        catch { }
                        id = id ?? Path.GetFileName(d);
                        if (!allCopies.TryGetValue(id, out var cl)) allCopies[id] = cl = new List<string>();
                        cl.Add(d);
                        // ((0.9.14, #668) a folder with a mod.json directly in the game's own mods folder: a player's copy, see GameCopy)
                        if (gameMods != null && string.Equals(root, gameMods, StringComparison.OrdinalIgnoreCase) && !inGame.ContainsKey(id) && File.Exists(Path.Combine(d, "mod.json"))) inGame[id] = d;
                        if (!map.ContainsKey(id)) map[id] = d;
                        else if (localFirst && local.Any(l => map[id].StartsWith(l, StringComparison.OrdinalIgnoreCase)))
                            lock (dupLocal) if (!dupLocal.ContainsKey(id)) dupLocal[id] = map[id];
                    }
                }
                catch { }
            }
            lock (copiesGate) { copies = allCopies; localRoots = local; }
            lock (copiesGate) gameCopies = inGame;   // (0.9.14, #668)
            return map;
        }

        // ---- (0.9.14, #668) the mods put by hand into the game's own mods folder
        // #668 (2026-12-24, JumperGaming's host and oleks, 0.9.13, 137 mods): a resynchronisation every 3 to 4 minutes, 8 in 29
        // minutes of play, "vehicles" apart at the first check after every load (a train with 180 passengers on one game and 150
        // on the other). 59 of the 137 mods were in the game's own folder (<game>\mods\<folder>, as Transport Fever 2's mods were
        // installed; the game gives them the source "BuiltInMods", as its own mods of mods\release: "modHubId=BuiltInMods,mw_br189"),
        // and the two PCs did not hold the same files there: BR 189 was "rev. 2" on the host's game and "rev. 1" on oleks's, which
        // hid 31 of its models at every load. The game's log told which copy it ran ("Multiple (2) mods with same id found
        // mw_br101, the one from mods/mw_br101/ has been selected": 16 times in the two logs, always the game folder's copy; #315:
        // the same line for a mod that was in local\mods too).
        // MPFever compared none of them: a mod of source "BuiltInMods" was "the game's own", with no fingerprint.
        // Now a mod found in the game's mods folder, outside the game's own mods (mods\release: the campaign, the sandbox...,
        // the same files on every PC of a game build, left alone as before), is a player's copy: the host sends its fingerprint
        // and every player's launcher compares the copy its game runs with it, as for a mod of the Mod Hub ("other version than
        // the host's", the join stops before the load). A player's copy there is also the one compared for a mod the host has from
        // a Mod Hub, as the game takes it before any other. MPFEVER_BUILTINCHECK=0: not compared, as before.
        public static bool BuiltInCheckOn() => Environment.GetEnvironmentVariable("MPFEVER_BUILTINCHECK") != "0";

        static Dictionary<string, string> gameCopies = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        /// <summary>(selftest, with TestDirs) the copies in the game's own mods folder: id, folder</summary>
        internal static Dictionary<string, string> TestGameCopies;

        /// <summary>(0.9.14, #668) The copy of a mod in the game's own mods folder (&lt;game&gt;\mods\&lt;folder&gt; with a mod.json), put
        /// there by a player: the copy the game runs when there is one. Null when there is none; the game's own mods
        /// (mods\release) never count.</summary>
        public static string GameCopy(string id)
        {
            if (id == null) return null;
            if (TestDirs != null) return TestGameCopies != null && TestGameCopies.TryGetValue(id, out var t) ? t : null;
            Dir(id);
            lock (copiesGate) return gameCopies.TryGetValue(id, out var d) ? d : null;
        }

        /// <summary>(0.9.14, #668) A differing mod's name for the messages, with the copy of the game's own mods folder that the
        /// game runs (its folder's name only: "mods\mw_br189").</summary>
        internal static string DiffersGameCopy(string name, string gameCopy) =>
            name + " (" + F("copie du dossier mods du jeu : {0}", "copy in the game's mods folder: {0}", "mods\\" + Path.GetFileName((gameCopy ?? "").TrimEnd('\\', '/'))) + ")";

        /// <summary>(0.9.14, #668) Whether the host's list gives this mod as one of the game's mods folder (its game's source
        /// "BuiltInMods"; a DLC is not).</summary>
        static bool GameFolderSource(Entry e) => e.Source.IndexOf("BuiltIn", StringComparison.OrdinalIgnoreCase) >= 0;

        /// <summary>(0.9.14, #668) The host (Describe): a mod its game runs from its own mods folder, put there by a player, gets
        /// that copy's fingerprint for the players' launchers to compare. The game's own mods (no copy of that kind) and the
        /// DLCs: none, as before.</summary>
        static Tuple<string, string, string> GameFolderInfo(Entry e, Tuple<string, string, string> i)
        {
            if (!GameFolderSource(e) || !BuiltInCheckOn()) return i;
            var gc = GameCopy(e.Id);
            return gc == null ? i : Tuple.Create(FingerprintOf(gc), i.Item2, i.Item3);
        }

        /// <summary>(0.9.14, #668) A player (Compare, after its own comparison of each mod of the host's list): the copy of the game's
        /// own mods folder counted, on either side.
        /// - A mod the host's game runs from its mods folder (the host sent its fingerprint): compared here for the first time,
        ///   with this PC's copy of its game's mods folder, else with the installed one. Another version: "differs", needed (a mod
        ///   of that source is never left out of a load, so no "play without it"), the join stops as for any other mod. Not found
        ///   here: left to the menu, which asks the game, as before.
        /// - A mod the host has from elsewhere (a Mod Hub, its own mods), of which this PC holds a copy in its game's mods folder:
        ///   that copy is the one this game runs, so the outcome is the one of that copy, in place of the installed one's.
        /// Returns the row's "fix" for the menu: "game" (this PC's copy in its game's mods folder is not the host's version),
        /// "hostgame" (the host's game runs a copy of its own mods folder, this PC's installed version is another), or null.</summary>
        static string GameFolderCompare(Entry e, Check c, ref string here, ref string personal, ref bool leaveOut)
        {
            if (!BuiltInCheckOn() || e.Fp == "" || e.Source.Equals("DLC", StringComparison.OrdinalIgnoreCase)) return null;
            var gc = GameCopy(e.Id);
            if (GameFolderSource(e))
            {
                var d = gc ?? Dir(e.Id);
                var fp = d == null ? "" : FingerprintOf(d);
                if (fp == "") return null;
                if (fp == e.Fp) { here = "ok"; return null; }
                here = "differs"; personal = ""; leaveOut = false;
                c.Differs.Add(gc != null ? DiffersGameCopy(e.Name, gc) : e.Name);
                return gc != null ? "game" : "hostgame";
            }
            // (only where the two versions were compared: a copy moved out, a mod installed since the start or not found stay so)
            if (gc == null || (here != "ok" && here != "differs")) return null;
            var mine = FingerprintOf(gc);
            if (mine == "") return null;
            if (here == "differs" && personal == "") c.Differs.Remove(DiffersName(e.Name, DuplicateLocal(e.Id)));
            here = mine == e.Fp ? "ok" : "differs";
            if (here != "differs" || personal != "") return null;
            c.Differs.Add(DiffersGameCopy(e.Name, gc));
            return "game";
        }

        // (0.8.1, MODOLDCOPY) every copy of each mod found (in the scan's order) and this player's own mods folders (local\mods,
        // staging_area). The user's PC, 2026-11-10: Industry Evolution, Auto Line Namer and Auto Color Lines had old copies in
        // local\mods (from 2026-10-22/23), which the game takes in place of the Mod Hub's: the lobby said "other version than the
        // host's" whatever the player did (downloading the mod again updated the Mod Hub's copy, which the game ignores)
        static readonly object copiesGate = new object();
        static Dictionary<string, List<string>> copies = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);
        static List<string> localRoots = new List<string>();

        /// <summary>(0.8.1) Whether a folder is inside one of `roots`.</summary>
        internal static bool InRoots(string d, IEnumerable<string> roots)
        {
            try
            {
                var full = Path.GetFullPath(d).TrimEnd('\\', '/');
                return roots.Any(r => { try { return full.StartsWith(Path.GetFullPath(r).TrimEnd('\\', '/') + "\\", StringComparison.OrdinalIgnoreCase); } catch { return false; } });
            }
            catch { return false; }
        }

        /// <summary>(0.8.1) The folder of the copy of a mod the game takes when it is in this player's own mods (local\mods,
        /// staging_area), else null.</summary>
        public static string LocalCopy(string id)
        {
            var d = Dir(id);
            if (d == null) return null;
            lock (copiesGate) return InRoots(d, localRoots) ? d : null;
        }

        /// <summary>(0.8.1) The other copies of a mod than the one the game takes (the Mod Hub's, Steam Workshop's, the game's folder).</summary>
        public static List<string> OtherCopies(string id)
        {
            var d = Dir(id);
            lock (copiesGate)
                return id != null && copies.TryGetValue(id, out var l) ? l.Where(x => !string.Equals(x, d, StringComparison.OrdinalIgnoreCase)).ToList() : new List<string>();
        }

        /// <summary>(0.8.1, MODOLDCOPY) A mod in another version than the host's whose copy the game takes is in this player's own
        /// mods: "hub" when another copy here (the Mod Hub's...) is the host's version, "local" otherwise (moved out, the Mod Hub
        /// or the host gives the host's version), "" when the copy is not a local one. MPFEVER_MODOLDCOPY=0: "", as before.</summary>
        public static string OldCopyFix(string id, string hostFp)
        {
            if (Environment.GetEnvironmentVariable("MPFEVER_MODOLDCOPY") == "0" || LocalCopy(id) == null) return "";
            foreach (var o in OtherCopies(id))
                if (!string.IsNullOrEmpty(hostFp) && FingerprintOf(o) == hostFp) return "hub";
            return "local";
        }

        /// <summary>(0.8.1) The mods whose local copy was moved out by this launcher: the game keeps the copy it found when it
        /// started, so it must be started again (cleared when the launcher starts a game).</summary>
        public static readonly HashSet<string> MovedOut = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        /// <summary>(0.8.1, MODOLDCOPY) The copy of a mod the game takes, in this player's own mods, moved out of them, next to
        /// them (local\mpfever-old-mods\&lt;date&gt;\&lt;folder&gt;, where the game never looks), with where-it-was.txt. A rename on
        /// the same disk: never half moved (a file the game holds open: nothing moves, the error says so). Returns where it went.</summary>
        public static string MoveLocalCopy(string id)
        {
            var d = LocalCopy(id);
            if (d == null) throw new InvalidOperationException("not in the local mods");
            var to = MoveOut(d);
            lock (dupLocal) dupLocal.Remove(id);
            lock (dupSaid) dupSaid.Remove(id);
            lock (MovedOut) MovedOut.Add(id);
            Rescan();
            return to;
        }

        /// <summary>(0.8.1) A mod's folder moved into &lt;its root's parent&gt;\mpfever-old-mods\&lt;date&gt;\&lt;folder&gt;.</summary>
        internal static string MoveOut(string d)
        {
            var full = Path.GetFullPath(d).TrimEnd('\\', '/');
            var root = Path.GetDirectoryName(full);
            var baseDir = Path.Combine(Path.GetDirectoryName(root), "mpfever-old-mods", DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture));
            var into = baseDir;
            for (int i = 2; Directory.Exists(Path.Combine(into, Path.GetFileName(full))); i++) into = baseDir + "-" + i.ToString(CultureInfo.InvariantCulture);
            Directory.CreateDirectory(into);
            var to = Path.Combine(into, Path.GetFileName(full));
            Directory.Move(full, to);
            try { File.AppendAllText(Path.Combine(into, "where-it-was.txt"), full + "\r\n"); } catch { }
            return to;
        }

        // (0.7.7) a mod installed in local\mods (or staging_area) and from the Mod Hub too: id -> the local folder the game runs
        static readonly Dictionary<string, string> dupLocal = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        static readonly HashSet<string> dupSaid = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        /// <summary>(0.7.7) The local copy the game runs of a mod also installed from the Mod Hub, or null; logged once.</summary>
        public static string DuplicateLocal(string id)
        {
            if (id == null) return null;
            Dir(id);
            string d;
            lock (dupLocal) if (!dupLocal.TryGetValue(id, out d)) return null;
            lock (dupSaid)
                if (dupSaid.Add(id))
                    Log.Warn(F("Le mod {0} est installé deux fois : le jeu utilise la copie de {1}, celle du Mod Hub est ignorée. Supprimez la copie locale pour jouer la version du Mod Hub.",
                        "The mod {0} is installed twice: the game runs the copy in {1}, the Mod Hub's is ignored. Delete the local copy to play the Mod Hub's version.", id, d));
            return d;
        }

        /// <summary>(0.7.7) A differing mod's name for the messages, with the local copy that replaces the Mod Hub's when that is why.</summary>
        internal static string DiffersName(string name, string localCopy) =>
            string.IsNullOrEmpty(localCopy) ? name : name + " (" + F("copie locale {0}, qui remplace celle du Mod Hub", "local copy {0}, which replaces the Mod Hub's", localCopy) + ")";

        // ---- what a mod is

        static readonly Regex Skip = new Regex(@"(^|[\\/])(texture_metadata_cache\.lua|_metadata|texture_cache)([\\/]|$)|\.cache$", RegexOptions.IgnoreCase);

        /// <summary>The version of an installed mod: its files' paths and sizes, and the contents of its scripts and data.</summary>
        public static string Fingerprint(string dir)
        {
            try
            {
                var files = Directory.GetFiles(dir, "*", SearchOption.AllDirectories)
                    .Select(f => f.Substring(dir.Length).TrimStart('\\', '/').Replace('\\', '/'))
                    .Where(r => !Skip.IsMatch(r)).OrderBy(r => r, StringComparer.Ordinal).ToList();
                using (var sha = SHA1.Create())
                using (var md5 = MD5.Create())
                {
                    var sb = new StringBuilder();
                    foreach (var r in files)
                    {
                        var fi = new FileInfo(Path.Combine(dir, r));
                        sb.Append(r.ToLowerInvariant()).Append(':').Append(fi.Length);
                        var ext = Path.GetExtension(r).ToLowerInvariant();
                        if ((ext == ".lua" || ext == ".json" || ext == ".tl") && fi.Length < 4000000)
                            sb.Append(':').Append(BitConverter.ToString(md5.ComputeHash(File.ReadAllBytes(fi.FullName))).Replace("-", ""));
                        sb.Append('\n');
                    }
                    return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(sb.ToString()))).Replace("-", "").Substring(0, 12).ToLowerInvariant();
                }
            }
            catch { return ""; }
        }

        static readonly Regex RunScript = new Regex("\"(pre|post)?[Rr]unScript\"\\s*:\\s*\\{\\s*\"fileName\"\\s*:\\s*\"[^\"]+\"");

        /// <summary>sim: a game script that runs in the simulation (it can change the game by itself); ui: interface only;
        /// load: the game's data changed when it loads (the same on every PC with the same version); assets: models only.</summary>
        public static string Kind(string dir)
        {
            try
            {
                bool ui = false, load = false;
                foreach (var f in Directory.GetFiles(dir, "*.lua", SearchOption.AllDirectories))
                {
                    var name = Path.GetFileName(f).ToLowerInvariant();
                    var rel = f.Replace('\\', '/').ToLowerInvariant();
                    if (name.EndsWith(".gs.lua") || rel.Contains("/game_script/"))
                    {
                        var s = File.ReadAllText(f);
                        if (s.Contains("updateScript") || s.Contains("handleEventScript") || (rel.Contains("/game_script/") && Regex.IsMatch(s, @"\b(update|handleEvent)\s*=")))
                            return Sim;
                        ui = true;
                    }
                    else if (name.EndsWith(".res.lua") && new FileInfo(f).Length < 200000)
                    {
                        var s = File.ReadAllText(f);
                        if (s.Contains("react-")) ui = true;
                    }
                    else if (name == "mod.lua" && Regex.IsMatch(File.ReadAllText(f), @"\b(runFn|postRunFn|preRunFn)\b")) load = true;
                }
                var mj = Path.Combine(dir, "mod.json");
                if (File.Exists(mj) && RunScript.IsMatch(File.ReadAllText(mj))) load = true;
                return ui ? Ui : load ? Load : Assets;
            }
            catch { return ""; }
        }

        // (0.8.17) a mod's Lua file that reads MPFever's public API (package.loaded["mpfever"] or package.loaded.mpfever)
        internal static readonly Regex ApiUse = new Regex(@"package\.loaded\s*(\[\s*[""']mpfever[""']\s*\]|\.mpfever\b)");

        /// <summary>(0.8.17) Whether a mod's folder uses MPFever's public API (docs/MOD-API.md): one of its Lua files reads
        /// package.loaded["mpfever"]. MPFever's own folder never counts.</summary>
        public static bool UsesApi(string dir)
        {
            try
            {
                if (dir == null || Path.GetFileName(dir.TrimEnd('\\', '/')).StartsWith("mpfever", StringComparison.OrdinalIgnoreCase)) return false;
                foreach (var f in Directory.GetFiles(dir, "*.lua", SearchOption.AllDirectories))
                    if (new FileInfo(f).Length < 4000000 && ApiUse.IsMatch(File.ReadAllText(f))) return true;
            }
            catch { }
            return false;
        }

        static readonly Dictionary<string, bool> apiCache = new Dictionary<string, bool>();

        /// <summary>UsesApi of an installed mod, once per folder and date (false when it is not installed here).</summary>
        static bool ApiOf(string id)
        {
            var d = Dir(id);
            if (d == null) return false;
            string key = Stamp(d);
            lock (apiCache)
            {
                if (apiCache.TryGetValue(key, out var b)) return b;
                b = UsesApi(d);
                apiCache[key] = b;
                return b;
            }
        }

        // (0.9.16) one reading per mod and stamp, whoever asks first; a second one who asks meanwhile waits for it
        static readonly Dictionary<string, Lazy<Tuple<string, string, string>>> infoCache = new Dictionary<string, Lazy<Tuple<string, string, string>>>();

        /// <summary>(0.8.1, MODFPSTAMP) What tells that a mod's folder changed: its files' count, sizes and dates. Before, the
        /// folder's own date, which a file replaced in it (a player copying the host's files over theirs) does not change: the
        /// launcher kept the old version until it was started again. MPFEVER_MODFPSTAMP=0: the folder's date, as before.</summary>
        internal static string Stamp(string d)
        {
            try
            {
                long t = Directory.GetLastWriteTimeUtc(d).Ticks;
                if (Environment.GetEnvironmentVariable("MPFEVER_MODFPSTAMP") == "0") return d + "@" + t;
                long n = 0, size = 0, sum = 0;
                foreach (var f in new DirectoryInfo(d).EnumerateFiles("*", SearchOption.AllDirectories))
                {
                    n++;
                    size += f.Length;
                    sum = unchecked(sum * 31 + f.LastWriteTimeUtc.Ticks);
                }
                return d + "@" + t + "/" + n + "/" + size + "/" + sum;
            }
            catch { return d; }
        }

        static readonly Dictionary<string, string> fpCache = new Dictionary<string, string>();

        /// <summary>(0.8.1) The fingerprint of any copy of a mod, computed once per folder and stamp.</summary>
        static string FingerprintOf(string d)
        {
            var key = Stamp(d);
            lock (fpCache) if (fpCache.TryGetValue(key, out var f)) return f;
            var fp = Fingerprint(d);
            lock (fpCache) fpCache[key] = fp;
            return fp;
        }

        /// <summary>The fingerprint, kind and personal verdict ("" = personal, else why not) of an installed mod ("" and "not
        /// installed" when not found here), computed once per folder and date.</summary>
        static Tuple<string, string, string> Info(string id)
        {
            var d = Dir(id);
            if (d == null) return Tuple.Create("", "", "not installed");
            var t = InfoOf(d, Stamp(d));
            // ((0.9.13, #645 #648) a mod whose absence changes how a savegame loads is never personal, see LoadUnsafe)
            if (t.Item3 == "" && IsLoadUnsafe(id)) return Tuple.Create(t.Item1, t.Item2, LoadUnsafeWhy);
            return t;
        }

        static Tuple<string, string, string> InfoOf(string d, string key)
        {
            Lazy<Tuple<string, string, string>> l;
            lock (infoCache)
            {
                LoadKnownMods();
                if (!infoCache.TryGetValue(key, out l))
                    infoCache[key] = l = new Lazy<Tuple<string, string, string>>(() =>
                    {
                        System.Threading.Interlocked.Increment(ref ModsReadNow);
                        return Tuple.Create(Fingerprint(d), Kind(d), Personal(d));
                    });
            }
            return l.Value;
        }

        // ---- (0.9.16) what the installed mods are, kept from one start of MPFever to the next
        // Domi (Domenik, Discord, 2026-12-29): the launcher did not answer for 7 minutes before the game started. The menu's list of
        // this player's personal mods (MineView) read every file of every installed mod, the ones no game uses too, on the window's
        // thread, before the game was started, and all over again at each start of MPFever: 9 s with 105 mods on the developer's PC,
        // 6 to 9 minutes on Domenik's at the first start of a day, 70 to 95 s when started again soon after; in the reports, 43 of
        // 248 starts waited for 30 s or more. Now the game starts first and the mods are read on a thread of their own (MainForm,
        // SafeMineView; MPFEVER_MODSLATER=0: as before), and what was found is kept in mpfever_mods.txt beside MPFever.exe, by the
        // mod's stamp (its files' count, sizes and dates): only the mods that changed are read again. Another version of MPFever, or
        // another setting of the verdict, reads them all. MPFEVER_MODSKNOWN=0: nothing kept.
        internal static string KnownModsFileForTest;
        static string KnownModsFile => KnownModsFileForTest ?? Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "mpfever_mods.txt");
        static bool KnownModsOn => Environment.GetEnvironmentVariable("MPFEVER_MODSKNOWN") != "0" && Environment.GetEnvironmentVariable("MPFEVER_MODFPSTAMP") != "0"
            && (TestDirs == null || KnownModsFileForTest != null);
        /// <summary>How many mods' files were read since MPFever started (not taken from mpfever_mods.txt).</summary>
        internal static int ModsReadNow;
        static bool knownLoaded;
        static int knownSavedAt;   // (ModsReadNow at the last save)
        static HashSet<string> knownInFile = new HashSet<string>();

        /// <summary>The file's first line: what its verdicts depend on.</summary>
        static string KnownModsHead()
        {
            var env = new List<string>();
            foreach (System.Collections.DictionaryEntry kv in Environment.GetEnvironmentVariables())
            {
                var k = kv.Key as string ?? "";
                if (k.StartsWith("MPFEVER_PERSONAL", StringComparison.OrdinalIgnoreCase) || k.StartsWith("MPFEVER_MODROOT", StringComparison.OrdinalIgnoreCase)) env.Add(k.ToUpperInvariant() + "=" + kv.Value);
            }
            env.Sort(StringComparer.Ordinal);
            return "MPFever " + MainForm.Version + " mods " + string.Join(" ", env);
        }

        // (under the lock of infoCache)
        static void LoadKnownMods()
        {
            if (knownLoaded) return;
            knownLoaded = true;
            if (!KnownModsOn) return;
            try
            {
                if (!File.Exists(KnownModsFile)) return;
                var ls = File.ReadAllLines(KnownModsFile);
                if (ls.Length == 0 || ls[0] != KnownModsHead()) return;
                foreach (var l in ls.Skip(1))
                {
                    // (a line cut short, or not as written here: that mod is read again)
                    var p = l.Split('\t');
                    if (p.Length != 5 || p[4] != "." || p[1].Length != 12 || p[2] == "" || infoCache.ContainsKey(p[0])) continue;
                    var t = Tuple.Create(p[1], p[2], p[3]);
                    var lz = new Lazy<Tuple<string, string, string>>(() => t);
                    var made = lz.Value;
                    infoCache[p[0]] = lz;
                    knownInFile.Add(p[0]);
                }
            }
            catch { }
        }

        /// <summary>(tests) Forgets everything read, as a new start of MPFever.</summary>
        internal static void ForgetKnownMods()
        {
            lock (infoCache) { infoCache.Clear(); knownInFile.Clear(); knownLoaded = false; knownSavedAt = ModsReadNow; }
            mineKnown = null;
        }

        /// <summary>Keeps what was found of the mods installed now (their stamps); a mod that could not be read whole is not kept.</summary>
        static void SaveKnownMods(List<string> keys)
        {
            if (!KnownModsOn) return;
            var sb = new StringBuilder(KnownModsHead()).Append('\n');
            var kept = new HashSet<string>();
            lock (infoCache)
            {
                if (knownSavedAt == ModsReadNow && knownInFile.SetEquals(keys)) return;
                foreach (var k in keys)
                {
                    if (!infoCache.TryGetValue(k, out var l) || !l.IsValueCreated) continue;
                    var t = l.Value;
                    if (t.Item1.Length != 12 || t.Item2 == "" || t.Item3.StartsWith("unreadable", StringComparison.Ordinal)) continue;
                    if (k.IndexOfAny(new[] { '\t', '\r', '\n' }) >= 0 || t.Item3.IndexOfAny(new[] { '\t', '\r', '\n' }) >= 0) continue;
                    if (kept.Add(k)) sb.Append(k).Append('\t').Append(t.Item1).Append('\t').Append(t.Item2).Append('\t').Append(t.Item3).Append("\t.\n");
                }
                knownSavedAt = ModsReadNow;
                knownInFile = kept;
            }
            var tmp = KnownModsFile + "." + System.Diagnostics.Process.GetCurrentProcess().Id + ".tmp";
            try
            {
                File.WriteAllText(tmp, sb.ToString(), new UTF8Encoding(false));
                if (File.Exists(KnownModsFile)) File.Replace(tmp, KnownModsFile, null); else File.Move(tmp, KnownModsFile);
            }
            catch { try { File.Delete(tmp); } catch { } }
        }

        // (0.9.13, #645 #648: lukas and Philipp, two evenings, 0.9.11) "Grid Build Menu" (grid_build_menu, mod.io 6428725) holds
        // interface files only and was found personal: lukas, the host, had it in the savegame, Philipp did not have it at all, so
        // his launcher left it out of his loads of lukas's game ("drop grid_build_menu"). Every such load made another world: at the
        // load Philipp's game removed 110 entities lukas's kept (load_diag_1.txt: "- 2 1191066 110", free-id queue 362 against
        // 252 with the same 194861 entities), at the first step its StockListSystem made its new entity at a freed number (10992)
        // and lukas's at a new one, and from then on the games were reloaded every 5 minutes, both evenings. The 0.9.12 fallback
        // (the mods a player TURNED OFF loaded again at the next resynchronisation) could not help: Philipp's PC did not have the
        // mod. Other personal mods left out or added did not part the loads in the reports read since 0.9.8.
        // Now such a mod is not personal: the host's list says so (no "auto" mark), every player needs it as any other mod of the
        // savegame (the launcher gets it from the Mod Hub or the host as it does for those) and nobody adds it to a game without
        // it. Known ones are listed here; a session that proves another (OnLoadSplit: the loads apart with a mod left out) notes
        // it in the settings ("personal.unsafe") on every PC of that session. A mod taken for personal by hand (Forced) stays
        // the player's own choice. MPFEVER_PERSONALUNSAFE=0: as in 0.9.12.
        static readonly HashSet<string> LoadUnsafeKnown = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "grid_build_menu" };
        /// <summary>The mods a session proved to change a load when left out (settings personal.unsafe, see MainForm).</summary>
        public static HashSet<string> LoadUnsafeLearned = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public const string LoadUnsafeWhy = "left out of one game, it changes how the savegame loads (#648)";

        public static bool IsLoadUnsafe(string id)
        {
            if (string.IsNullOrEmpty(id) || Environment.GetEnvironmentVariable("MPFEVER_PERSONALUNSAFE") == "0") return false;
            if (LoadUnsafeKnown.Contains(id)) return true;
            lock (LoadUnsafeLearned) return LoadUnsafeLearned.Contains(id);
        }

        /// <summary>(0.9.13, #648) The mods left out of a game's load, from the games' "loadMods" texts ("-id,+id"): what a load
        /// split teaches (see OnLoadSplit). Ids only (letters, digits, _ . -), without mpfever_1.</summary>
        public static List<string> DroppedIds(IEnumerable<string> loadMods)
        {
            var r = new List<string>();
            foreach (var v in loadMods ?? new string[0])
                foreach (var t in (v ?? "").Trim().Trim('"').Split(','))
                {
                    string x = t.Trim();
                    if (!x.StartsWith("-")) continue;
                    x = x.Substring(1).Trim();
                    if (x == "" || !Regex.IsMatch(x, @"^[A-Za-z0-9_.\-]{1,80}$") || x.Equals("mpfever_1", StringComparison.OrdinalIgnoreCase)) continue;
                    if (!r.Contains(x, StringComparer.OrdinalIgnoreCase)) r.Add(x);
                }
            return r;
        }

        /// <summary>(0.9.13, #648) Notes mods as changing a load when left out; true when one is new.</summary>
        public static bool LearnLoadUnsafe(IEnumerable<string> ids)
        {
            bool fresh = false;
            lock (LoadUnsafeLearned)
                foreach (var id in ids ?? new string[0])
                    if (!string.IsNullOrWhiteSpace(id) && !LoadUnsafeKnown.Contains(id.Trim()) && LoadUnsafeLearned.Count < 200 && LoadUnsafeLearned.Add(id.Trim())) fresh = true;
            return fresh;
        }

        static readonly Dictionary<string, string> sizeCache = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

        /// <summary>The size of an installed mod's folder in MB (one decimal), "" when it is not installed here.</summary>
        public static string SizeMb(string id)
        {
            var d = StoreDir(id) ?? Dir(id);
            if (d == null) return "";
            lock (sizeCache)
            {
                if (sizeCache.TryGetValue(d, out var v)) return v;
                long n = 0;
                try { foreach (var f in Directory.GetFiles(d, "*", SearchOption.AllDirectories)) n += new FileInfo(f).Length; } catch { }
                v = (n / 1048576.0).ToString("0.0", System.Globalization.CultureInfo.InvariantCulture);
                sizeCache[d] = v;
                return v;
            }
        }

        // ---- personal mods

        /// <summary>This player's choices (settings personal.forced / personal.off, see MainForm): mods taken for personal by
        /// hand, and personal mods turned off.</summary>
        public static HashSet<string> Forced = new HashSet<string>(StringComparer.OrdinalIgnoreCase), Off = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        static readonly string[] InertExt = { ".tga", ".dds", ".png", ".jpg", ".jpeg", ".ttf", ".otf", ".md", ".txt", ".json" };
        static readonly Regex ResourceDir = new Regex(@"(^|/)(construction|constructions|model|models|vehicle|vehicles|multiple_unit|street|streets|track|tracks|bridge|bridges|tunnel|tunnels|config|names|terrain|environment|industry|industries|town|towns|landuse|game_script|scripts|shaders|textures|sound|sounds|animation|ground_texture|autogroundtex|asset|assets)/", RegexOptions.IgnoreCase);
        // (0.8.17) the game's other content folders (base/content of build 40425), see Personal
        static readonly Regex WorldDir = new Regex(@"(^|/)(infrastructure|depots|depot|stations|station|buildings|building|cargos|cargo|landmarks|landmark|rendering|warehouses|warehouse|economy|climates|climate|characters|animal|animals|placeholders|game_mechanics|mission|missions|materials|material|vegetation|trees|edge_addons|signals|signal|airports|harbours|harbors|ports)/", RegexOptions.IgnoreCase);
        /// <summary>(0.8.17) A Lua file named as a resource of the world: "&lt;name&gt;.&lt;kind&gt;.lua" whose kind is not an interface's
        /// (plain Lua, .res.lua, .css.lua, .gres.lua, .lang.lua, and .script.lua: a script, judged by what it does as before, the
        /// interface scripts of zhenya's mods are .script.lua in gui/). Fails closed: any other kind counts.</summary>
        public static bool WorldLua(string fileName)
        {
            var n = (fileName ?? "").ToLowerInvariant();
            if (!n.EndsWith(".lua")) return false;
            var stem = n.Substring(0, n.Length - 4);
            int dot = stem.LastIndexOf('.');
            if (dot < 0) return false;
            var kind = stem.Substring(dot + 1);
            // ((0.8.17, the review) the world's kinds by name, the base game's (base/content of build 40425): a library named
            // "dkjson.min.lua" or "ui.helpers.lua" stays an interface's file)
            return WorldKinds.Contains(kind);
        }
        static readonly HashSet<string> WorldKinds = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "con", "module", "mat", "gtex", "prog", "snd", "street_template", "track_template", "street", "track", "bridge", "tunnel",
            "edge", "cargo", "cargoclass", "trf", "gen", "tree", "env", "clima", "eco", "node", "builder_audio", "prop", "tec", "cmf",
            "rcr", "trl", "names", "terrain", "town", "industry", "vehicle", "model", "metacon", "multiple_unit", "animal", "climate",
        };
        static readonly Regex Unsafe = new Regex(@"\bapi\s*\.\s*cmd\b|\bsendCommand\b|\bmake[A-Z]\w*Cmd\b|\bgame\s*\.\s*(interface|config)\b|\baddModifier\b|\b(addAsTable|setAsTable|removeAsTable|setVisible)\b|Rep\s*[.:]\s*(add|set|remove)\b|\b(loadstring|dofile|loadfile|setfenv|rawset)\b|\bload\s*\(|_ENV|_G\s*\[|\bdebug\s*\.|\bapp\s*\.\s*(loadGame|stopGame|quit|saveGame)|\b(updateScript|handleEventScript|guiUpdate|guiHandleEvent)\b");

        /// <summary>Whether a mod only changes its player's interface: "" when it does, else the first reason it may not (fails
        /// closed: a file it cannot account for makes it shared). Personal: GUI scripts and resources (react plugins and
        /// replacements, styles, strings, icons) that send no command, write no resource, run no game script and no script at
        /// load, and load no code by a name made at run time.</summary>
        public static string Personal(string dir)
        {
            try
            {
                var mj = Path.Combine(dir, "mod.json");
                if (!File.Exists(mj)) return "no mod.json";
                var json = File.ReadAllText(mj);
                if (!ModIdRx.IsMatch(json)) return "mod.json without modId";
                if (RunScript.IsMatch(json)) return "a script runs when the game loads";
                if (Regex.IsMatch(json, "\"archives\"\\s*:\\s*\\[")) return "archives of content";
                var cj = Path.Combine(dir, "_content.json");
                if (File.Exists(cj) && Regex.IsMatch(File.ReadAllText(cj), "\"archives\"\\s*:\\s*\\[")) return "archives of content";
                int n = 0;
                foreach (var f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
                {
                    if (++n > 400) return "too many files";
                    var rel = f.Substring(dir.Length).TrimStart('\\', '/').Replace('\\', '/');
                    if (Skip.IsMatch(rel)) continue;
                    var name = Path.GetFileName(rel).ToLowerInvariant();
                    var ext = Path.GetExtension(name);
                    string inner;
                    if (!rel.StartsWith("content/", StringComparison.OrdinalIgnoreCase))
                    {
                        if (name == "mod.lua") return "mod.lua";
                        // (0.8.6, #280) the game also loads resources from a mod's own root, as a mod of TF2's layout puts them
                        // ("Canadian Names": names/canada_wp/canada_wp.names.lua, no content/ folder; the game read its name list
                        // "spearin_names_canadian::/names/canada_wp/canada_wp.names"). Taken for an interface mod, the host's game had
                        // it and the player's left it out: the player's game crashed on the first name it looked for. The root's files
                        // are read as content/'s (mod.json, the images and texts stay inert). MPFEVER_MODROOTFILES=0: outside
                        // content/ nothing counts, as before
                        if (Environment.GetEnvironmentVariable("MPFEVER_MODROOTFILES") == "0") continue;
                        if (name == "mod.json" || !rel.Contains("/") && InertExt.Contains(ext)) continue;
                        inner = rel;
                    }
                    else inner = rel.Substring(8);
                    if (ResourceDir.IsMatch("/" + inner)) return "game resources (" + inner + ")";
                    // (0.8.17, #402 #403: BeunHaas34's "Narrow One-Way Tram Track", griese_narrow_single_tram: one street template,
                    // content/infrastructure/griese_single_tram/narrow.street_template.lua, and its images. "infrastructure" was not
                    // among the folders of game resources and a street template is plain Lua: taken for an interface mod, the host's
                    // game had it and P0WeRZz's left it out; every street of it was refused there and the games were reloaded.) The
                    // game's own content folders count too (WorldDir), and so does any Lua file named as a resource of the world
                    // ("<name>.<kind>.lua": street_template, con, module, mat, ...): only plain Lua, .res.lua (checked below), styles
                    // (.css.lua), interface resources (.gres.lua) and strings (.lang.lua) may be an interface's.
                    // MPFEVER_PERSONALWORLD=0: as before
                    if (Environment.GetEnvironmentVariable("MPFEVER_PERSONALWORLD") != "0")
                    {
                        // ((0.8.17, the review) not for an image or a text: an interface's icons may sit in "icons/stations/")
                        if (!InertExt.Contains(ext) && WorldDir.IsMatch("/" + inner)) return "game resources (" + inner + ")";
                        if (ext == ".lua" && WorldLua(name)) return "a resource of the game's world (" + inner + ")";
                    }
                    if (ext == ".lua")
                    {
                        if (name.EndsWith(".gs.lua")) return "a game script (" + inner + ")";
                        if (new FileInfo(f).Length > 2000000) return "a script too large to read (" + inner + ")";
                        var code = Regex.Replace(File.ReadAllText(f), @"--\[(=*)\[[\s\S]*?\]\1\]|--[^\n]*", "");
                        var m = Unsafe.Match(code);
                        if (m.Success) return m.Value.Trim() + " in " + inner;
                        if (name.EndsWith(".res.lua") && !Regex.IsMatch(code, "react-|\"?type\"?\\s*=\\s*\"(rename_scheme|rename_scheme_component|menu_category|menu_filter_category|drag_and_drop)\""))
                            return "a resource that is not the interface's (" + inner + ")";
                        continue;
                    }
                    if (InertExt.Contains(ext)) continue;
                    return "a file of the game's world (" + inner + ")";
                }
                return "";
            }
            catch (Exception e) { return "unreadable (" + e.Message + ")"; }
        }

        /// <summary>Every installed mod: its folder and whether it is personal, else why not (MPFever.exe --modscan).</summary>
        public static List<string> ScanReport()
        {
            var rows = new List<string>();
            foreach (var kv in Scan().OrderBy(x => x.Key, StringComparer.OrdinalIgnoreCase))
            {
                var why = Personal(kv.Value);
                rows.Add((why == "" ? "personal  " : "shared    ") + kv.Key + (why == "" ? "" : "  (" + why + ")") + "  " + kv.Value);
            }
            return rows;
        }

        /// <summary>A mod of the game itself (its mods folder: the campaign, sandbox...): never a player's personal mod.</summary>
        static bool GameOwn(string dir)
        {
            try
            {
                var g = GameInstall.FindGameDir();
                return g != null && Path.GetFullPath(dir).StartsWith(Path.GetFullPath(Path.Combine(g, "mods")), StringComparison.OrdinalIgnoreCase);
            }
            catch { return false; }
        }

        static readonly Dictionary<string, string> resCache = new Dictionary<string, string>();
        // (0.9.6, #471) the folders of the world's resources a Lua file of plain name may sit in (a train's multiple_unit.lua, a
        // street type of TF2's layout): with WorldLua, see WorldResources
        static readonly Regex WorldResDir = new Regex(@"(^|/)(model|models|construction|constructions|multiple_unit|vehicle|vehicles|street|streets|track|tracks|bridge|bridges|tunnel|tunnels|cargo|cargos|industry|industries|building|buildings|depot|depots|station|stations|landmark|landmarks|warehouse|warehouses|signals|signal|edge_addons|infrastructure|vegetation|trees|animals|animal|terrain|ground_texture|autogroundtex)/", RegexOptions.IgnoreCase);

        /// <summary>(0.9.6, #471) The first file of a mod that the host's world can use: a model, a mesh, a construction, a street or
        /// track type, a vehicle (its path; "" when it has none). A mod without such files may be left out of a player's game (at
        /// worst the games desync); a mod with them may not: the player's game crashes as soon as one of them is used (#151: at the
        /// load; #471: fritz took the host's 13 mods for personal, vehicle packs among them, and his game stopped when the host bought
        /// one of their vehicles, "ResTypeRep&lt;ModelAsset&gt;::Get 4539 &gt;= 4537"). Images, fonts and texts never count; a Lua file
        /// counts when it is named as a resource of the world (WorldLua) or sits in one of its folders. Fails closed: archives of
        /// content, more than 20000 files or an unreadable folder count.</summary>
        public static string WorldResources(string dir)
        {
            try
            {
                var key = Stamp(dir);
                lock (resCache) if (resCache.TryGetValue(key, out var known)) return known;
                string found = "";
                foreach (var j in new[] { "mod.json", "_content.json" })
                {
                    var p = Path.Combine(dir, j);
                    if (found == "" && File.Exists(p) && Regex.IsMatch(File.ReadAllText(p), "\"archives\"\\s*:\\s*\\[")) found = "archives of content (" + j + ")";
                }
                if (found == "")
                {
                    int n = 0;
                    foreach (var f in Directory.EnumerateFiles(dir, "*", SearchOption.AllDirectories))
                    {
                        if (++n > 20000) { found = "more than 20000 files"; break; }
                        var rel = f.Substring(dir.Length).TrimStart('\\', '/').Replace('\\', '/');
                        if (Skip.IsMatch(rel)) continue;
                        var name = Path.GetFileName(rel).ToLowerInvariant();
                        var ext = Path.GetExtension(name);
                        if (name == "mod.json" || name == "_content.json" || InertExt.Contains(ext)) continue;
                        if (ext == ".lua")
                        {
                            if (name != "mod.lua" && (WorldLua(name) || WorldResDir.IsMatch("/" + rel))) { found = rel; break; }
                            continue;
                        }
                        // (a model, a mesh, an animation, a material, a sound...)
                        found = rel;
                        break;
                    }
                }
                lock (resCache) resCache[key] = found;
                return found;
            }
            catch (Exception e) { return "unreadable (" + e.Message + ")"; }
        }

        /// <summary>(0.9.6, #471) Whether a host's mod holds things its world can use, so that no player may play without it: its
        /// host found such files in it (Res "1", see WorldResources), or, from a host before 0.9.6 that does not say (Res ""), a mod
        /// of objects or of data changed at the load (kind assets or load). The game's own mods and the DLCs: never.</summary>
        public static bool WithWorld(Entry e) => e != null && !BuiltIn(e) && (e.Res == "1" || (e.Res == "" && (e.Kind == Assets || e.Kind == Load)));

        /// <summary>(0.9.6, #471) Whether a host's mod taken for personal (by the host by hand, or by this player) may be left out of
        /// this player's game: found personal by its files on the host's PC ("auto"), or holding nothing its world can use.
        /// MPFEVER_PERSONALMODELS=0: always, as before.</summary>
        public static bool MayLeaveOut(Entry e) => e.P == "auto" || Environment.GetEnvironmentVariable("MPFEVER_PERSONALMODELS") == "0" || !WithWorld(e);

        /// <summary>A mod is personal here: found so (and not turned off), or taken for personal by hand.</summary>
        public static bool IsMine(string id)
        {
            if (string.IsNullOrEmpty(id) || Dir(id) == null || GameOwn(Dir(id))) return false;
            if (Forced.Contains(id)) return true;
            return !Off.Contains(id) && Info(id).Item3 == "";
        }

        /// <summary>This player's personal mods for the menu: "id|state|on" entries (state auto: found personal, forced: taken by
        /// hand), the installed mods found personal and those taken by hand.</summary>
        public static string MineView() { ReadMods(null); return MineViewKnown(); }

        // (0.9.16) the installed mods (not the game's own) as last read: found personal by their files or not; null: not read yet
        static volatile Dictionary<string, bool> mineKnown;

        /// <summary>(0.9.16) Every installed mod read (or known from the last time, see mpfever_mods.txt), for MineViewKnown; step:
        /// how many are done, of how many. Slow (minutes with many mods not known yet): never on the window's thread. Returns the
        /// number of mods.</summary>
        public static int ReadMods(Action<int, int> step)
        {
            Dictionary<string, string> all;
            lock (Known) { if (dirs == null || (DateTime.UtcNow - dirsAt).TotalSeconds > 30) { dirs = Scan(); dirsAt = DateTime.UtcNow; } all = new Dictionary<string, string>(dirs); }
            var ids = all.Keys.Where(id => !id.Equals("mpfever_1", StringComparison.OrdinalIgnoreCase) && !id.Equals("tpf3mp_1", StringComparison.OrdinalIgnoreCase)
                && !id.Equals("texture_cache", StringComparison.OrdinalIgnoreCase) && !GameOwn(all[id])).OrderBy(x => x, StringComparer.OrdinalIgnoreCase).ToList();
            var r = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
            var keys = new List<string>();
            foreach (var id in ids)
            {
                step?.Invoke(r.Count, ids.Count);
                var key = Stamp(all[id]);
                keys.Add(key);
                r[id] = InfoOf(all[id], key).Item3 == "" && !IsLoadUnsafe(id);
            }
            mineKnown = r;
            SaveKnownMods(keys);
            return ids.Count;
        }

        /// <summary>(0.9.16) MineView from what was read last, without a look at the disk ("" before the first reading).</summary>
        public static string MineViewKnown()
        {
            var known = mineKnown;
            if (known == null) return "";
            var rows = new List<string>();
            foreach (var kv in known.OrderBy(x => x.Key, StringComparer.OrdinalIgnoreCase))
            {
                bool auto = kv.Value, forced = Forced.Contains(kv.Key);
                if (!auto && !forced) continue;
                rows.Add(string.Join("|", Clean(kv.Key), auto ? "auto" : "forced", forced || !Off.Contains(kv.Key) ? "1" : "0"));
            }
            return string.Join(";;", rows);
        }

        /// <summary>A player's load of the host's game: the mods to leave out (the host's personal ones this player does not run,
        /// those this player took for personal and does not run) and this player's own to add. One "drop TAB id" or "add TAB
        /// id" line each (load_mods.txt in the game's session folder).</summary>
        public static string LoadPlan(string hostList)
        {
            var lines = new List<string>();
            var host = Parse(hostList);
            var hostIds = new HashSet<string>(host.Select(e => e.Id), StringComparer.OrdinalIgnoreCase);
            foreach (var e in host)
            {
                if (BuiltIn(e)) continue;
                // ((0.9.6, #471) never a mod whose things the host's world uses: see MayLeaveOut)
                bool personal = (e.P != "" || Forced.Contains(e.Id)) && MayLeaveOut(e);
                if (personal && !IsMine(e.Id)) lines.Add("drop\t" + e.Id);
            }
            Dictionary<string, string> all;
            lock (Known) { if (dirs == null) { dirs = Scan(); dirsAt = DateTime.UtcNow; } all = new Dictionary<string, string>(dirs); }
            foreach (var id in all.Keys.OrderBy(x => x, StringComparer.Ordinal))
                if (!hostIds.Contains(id) && !id.Equals("mpfever_1", StringComparison.OrdinalIgnoreCase) && IsMine(id)) lines.Add("add\t" + id);
            return string.Join("\n", lines) + (lines.Count > 0 ? "\n" : "");
        }

        /// <summary>(0.8.4, #233 #251) The mods of this player's load plan (LoadPlan) that may change the game: taken for personal
        /// by hand (by the host: "forced", or by this player), not found personal by their files. "-name": left out of this
        /// player's game, "+id": added to it. In #233/#251 a player's game ran without "DB Class 430" (a vehicle mod with a game
        /// script) while the host's had it: the games drifted apart. Empty when nothing of the kind (or MPFEVER_MODRISKCHAT=0).</summary>
        public static List<string> RiskyPlan(string hostList)
        {
            var r = new List<string>();
            if (Environment.GetEnvironmentVariable("MPFEVER_MODRISKCHAT") == "0") return r;
            var host = Parse(hostList);
            var hostIds = new HashSet<string>(host.Select(e => e.Id), StringComparer.OrdinalIgnoreCase);
            foreach (var e in host)
            {
                if (BuiltIn(e)) continue;
                bool personal = (e.P != "" || Forced.Contains(e.Id)) && MayLeaveOut(e);
                if (!personal || IsMine(e.Id)) continue;
                // (the host's "auto" ones change its interface only: left out without risk)
                if (e.P == "forced" || (e.P == "" && Forced.Contains(e.Id))) r.Add("-" + e.Name);
            }
            Dictionary<string, string> all;
            lock (Known) { if (dirs == null) { dirs = Scan(); dirsAt = DateTime.UtcNow; } all = new Dictionary<string, string>(dirs); }
            foreach (var id in all.Keys.OrderBy(x => x, StringComparer.Ordinal))
                if (!hostIds.Contains(id) && !id.Equals("mpfever_1", StringComparison.OrdinalIgnoreCase) && IsMine(id) && Forced.Contains(id) && Info(id).Item3 != "") r.Add("+" + id);
            return r;
        }

        public sealed class Entry { public string Id, Name, Source, Fp, Kind, P = "", Hub = "", Size = "", Res = ""; }

        public static List<Entry> Parse(string list)
        {
            var r = new List<Entry>();
            foreach (var e in (list ?? "").Split(new[] { ";;" }, StringSplitOptions.RemoveEmptyEntries))
            {
                var f = e.Split('|');
                if (f[0].Trim() == "") continue;
                r.Add(new Entry { Id = f[0].Trim(), Name = f.Length > 1 && f[1].Trim() != "" ? f[1].Trim() : f[0].Trim(), Source = f.Length > 2 ? f[2].Trim() : "",
                    Fp = f.Length > 3 ? f[3].Trim() : "", Kind = f.Length > 4 ? f[4].Trim() : "", P = f.Length > 5 ? f[5].Trim() : "",
                    Hub = f.Length > 6 ? f[6].Trim() : "", Size = f.Length > 7 ? f[7].Trim() : "", Res = f.Length > 8 ? f[8].Trim() : "" });
            }
            return r;
        }

        static string Clean(string s) => Regex.Replace(s ?? "", "[|;\\p{Cc}]", " ");

        static bool BuiltIn(Entry e) => e.Source.IndexOf("BuiltIn", StringComparison.OrdinalIgnoreCase) >= 0 || e.Source.Equals("DLC", StringComparison.OrdinalIgnoreCase);

        /// <summary>The host: its savegame's mods ("id|name|source", from its menu) with the fingerprint, kind and personal mark
        /// of each (auto: found personal, forced: taken for personal by the host).</summary>
        public static string Describe(string list)
        {
            return string.Join(";;", Parse(list).Select(e =>
            {
                var i = BuiltIn(e) ? Tuple.Create("", Assets, "built in") : Info(e.Id);
                i = GameFolderInfo(e, i);   // (0.9.14, #668) a copy put into the game's own mods folder: its fingerprint
                // (0.8.1) the host's (or server's) own old copy in local\mods: said in its log, every player would differ
                if (!BuiltIn(e)) DuplicateLocal(e.Id);
                string p = BuiltIn(e) || Off.Contains(e.Id) ? "" : Forced.Contains(e.Id) ? "forced" : i.Item3 == "" ? "auto" : "";
                // (the menu's list: its 4th field is the mod's Mod Hub number)
                string hub = Regex.Replace(e.Fp ?? "", "[^0-9A-Za-z_-]", "");
                string size = BuiltIn(e) ? "" : SizeMb(e.Id);
                // (0.9.6, #471) whether its folder holds things the world can use ("1"), none ("0"), "" when not found here or built in
                var dir = BuiltIn(e) ? null : Dir(e.Id);
                string res = dir == null ? "" : WorldResources(dir) != "" ? "1" : "0";
                return string.Join("|", Clean(e.Id), Clean(e.Name), Clean(e.Source), i.Item1, i.Item2, p, hub, size, res);
            }));
        }

        /// <summary>A player: the host's mods compared with this PC's. View: "id|name|source|kind|level|here|note|personal" for
        /// the menu, here = "ok", "differs" (another version), "notfound" (no folder found here: the menu asks the game whether it
        /// is installed), "" (not compared: the host's own list, a mod of the game itself, or a folder the host could not find);
        /// personal = "host" (the host's personal mod: not needed here), "mine" (taken for personal here), "" (needed as the
        /// host's). A personal one is never missing nor another version.</summary>
        public sealed class Check { public string View = ""; public List<string> Differs = new List<string>(), Missing = new List<string>(), Bad = new List<string>(), MissingIds = new List<string>(), Restart = new List<string>(); }

        public static Check Compare(string hostList, bool isHost)
        {
            var c = new Check();
            var rows = new List<string>();
            foreach (var e in Parse(hostList))
            {
                string here = "";
                string kind = e.Kind;
                // ((0.9.6, #471) a mod whose things the host's world uses is needed here even when taken for personal: see MayLeaveOut)
                bool leaveOut = MayLeaveOut(e);
                string personal = isHost ? (e.P != "" ? "host" : "") : (e.P != "" && leaveOut ? "host" : Forced.Contains(e.Id) && leaveOut ? "mine" : "");
                if (!isHost && !BuiltIn(e))
                {
                    var mine = Info(e.Id);
                    bool moved;
                    lock (MovedOut) moved = MovedOut.Contains(e.Id);
                    // (0.8.1) its old copy moved out by this launcher: the game still has the one it found at its start
                    if (moved && personal == "") { here = "restart"; c.Differs.Add(F("{0} (ancienne copie retirée : redémarrez le jeu)", "{0} (old copy moved out: restart the game)", e.Name)); }
                    // (0.9.8, #557) installed while the game ran: the game must start again before the host's game is loaded
                    else if (personal == "" && NewSinceLaunch(e.Id)) { here = "restartnew"; c.Restart.Add(e.Name); }
                    else if (Dir(e.Id) == null) { here = "notfound"; if (personal == "") { c.Missing.Add(e.Name); c.MissingIds.Add(e.Id); } }
                    else if (e.Fp != "" && mine.Item1 != "") { here = mine.Item1 == e.Fp ? "ok" : "differs"; if (here == "differs" && personal == "") c.Differs.Add(DiffersName(e.Name, DuplicateLocal(e.Id))); }
                    if (kind == "") kind = mine.Item2;
                }
                // (0.9.14, #668) ... and the copy of the game's own mods folder, the one a game runs: see GameFolderCompare
                string gameFix = isHost ? null : GameFolderCompare(e, c, ref here, ref personal, ref leaveOut);
                var v = Judge(e.Id, kind, !BuiltIn(e) && ApiOf(e.Id));
                if (v.Level == "bad") c.Bad.Add(e.Name);
                // (0.8.1, MODOLDCOPY) another version because of a copy in this player's own mods: "hub" or "local" (see OldCopyFix)
                string fix = here == "differs" && personal == "" ? OldCopyFix(e.Id, e.Fp) : "";
                if (gameFix != null) fix = gameFix;
                // (0.9.6, #471) "1": no "play without it" for this one (the menu hides its button)
                rows.Add(string.Join("|", Clean(e.Id), Clean(e.Name), Clean(e.Source), kind, v.Level, here, Clean(v.Note), personal, e.Hub, e.Size, fix, leaveOut ? "0" : "1"));
            }
            c.View = string.Join(";;", rows);
            return c;
        }

    }
}
