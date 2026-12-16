"""The build guard of the sharing system, on the bridge's side (0.9.8): SIM.shareCheck, SIM.buildGuardWhy, G.ownerSkip, the guard of
executeActionOnce and the builder's own check at the click (G.ownerSelf, G.ownerSelfClick).

The functions are taken from the real bridge file and run through lupa (Lua 5.2) with the real share module and small mocks. Cases:
  - a build that demolishes another company's construction is refused, naming the owner; with the right "b" it passes, but not when
    it also builds (a rebuild would take the construction from its owner): the right is to demolish;
  - the answer is the one for the build's own stamp (a.at): a right taken back a moment before the build is still there for a build
    stamped before the end, the same on a game whose state has the end and on one that has not yet; refused from the end on;
  - the option "grants" off: nothing is allowed (every demolition of another company's construction is refused, as before the option);
  - MPFEVER_BUILDGUARD=0 (the host's session setting) and MPFEVER_NOOWNERGUARD=1: no check; the per-game switch MPFEVER_NOBUILDGUARD is gone;
  - the diagnostic lines of the check only with MPFEVER_SHARELOG=1;
  - the replay of a native build (G.ownerSkip) and the script path (executeActionOnce) use the same function, with the build's stamp; the
    builder's own game checks its build at the click, held or released at once, and cancels it (G.ownerSelfClick);
  - the old "Other companies" combo of the station and depot windows stays while the option "grants" is off.
Needs lupa (pip install lupa). Run: python tests/test_shareguard098.py
"""
import os
import re
import sys

try:
    import lupa.lua52 as lua52
except ImportError:
    import lupa as _l
    lua52 = _l

HERE = os.path.dirname(os.path.abspath(__file__))
CONTENT = os.path.join(HERE, "..", "mod", "mpfever_1", "content")


def read(name):
    with open(os.path.join(CONTENT, name), encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n")


bridge = read("mpfever_bridge.script.lua")
share = read("mpfever_feat_share.lua")
ui = read("mpfever_ui.script.lua")

failures = []


def check(what, cond, extra=""):
    if not isinstance(what, str):
        what, cond = cond, what
    print(("  ok    " if cond else "  FAIL  ") + what + ("" if cond or not extra else "  [" + extra + "]"))
    if not cond:
        failures.append(what)


def block(src, start, end="\nend\n"):
    i = src.index(start)
    return src[i:src.index(end, i) + len(end)]


shareState = block(bridge, "SIM.shareState = function()")
shareCovers = block(bridge, "SIM.shareCovers = function(at)")
shareCheck = block(bridge, "SIM.shareCheck = function(fn, i, e, actor, owner, remove, at)")
ownerWait = block(bridge, "function G.ownerWait(a)")
buildGuard = block(bridge, "SIM.buildGuardWhy = function(co, prop, at, bind, needCover)")
ownerSkip = block(bridge, "function G.ownerSkip(a)")
ownerSelf = block(bridge, "G.ownerSelf = function(copy, at)")
ownerSelfClick = block(bridge, "G.ownerSelfClick = function(id, at)")

SETUP = r"""
ENV = {}
os = { getenv = function(k) return ENV[k] end, clock = function() return 0 end }
LOGS = {}
function log(s) LOGS[#LOGS + 1] = s end
SIM = {}
G = { bind = {}, myCo = 2, frames = 110, failidOn = function() return false end }
NATIVE, SAY = {}, {}
function nativeCtl(s) NATIVE[#NATIVE + 1] = s end
O = { event = function() return {} end, sendCommand = function() NATIVE[#NATIVE + 1] = "nop" end }
G.coSay = function(t) SAY[#SAY + 1] = t end
OWNER = { [701] = 1, [702] = 2 }                 -- construction -> owner company
R = { CO = { mode = "separate" }, ownerOf = function(e) return OWNER[e] end, resolve = function(x, b) return x.__ref end }
CO = { idOfEntity = function(reg, p) return p end, find = function(reg, id) return { name = "Co" .. id } end }
api = { engine = { getComponent = function(e, c) if OWNER[e] then return {} end return nil end }, type = { ComponentType = { CONSTRUCTION = 1 } } }
-- the options host: "grants" is on in the state's options
F = { on = function(o, id) return type(o) == "table" and o[id] == true end, parse = function(t) return { grants = t:find("grants=1", 1, true) ~= nil } end,
      load = function() end, byId = {} }
C = { feat = function() return F end, eco = function() return {} end, Tf = function(fr, en) return en end }
F.byId.share = M
M.rt.describe = function(env, e) if OWNER[e] == 1 then return "depot", "D:truck@9,9" end return nil end
M.rt.lots = function() return {} end
ST = { opts = { grants = true }, feat = { share = { grants = {}, gone = {} } } }
SIM.stGui = ST
SIM.stGuiAt = 10000
"""
GUARD = shareState + shareCovers + shareCheck + buildGuard + ownerWait + ownerSkip + ownerSelf + ownerSelfClick

L = lua52.LuaRuntime(unpack_returned_tuples=True)
M = L.execute(share)
L.globals().M = M
L.execute(SETUP)
L.execute(GUARD)


def run(code):
    return L.execute(code)


def grant(rights="b", frm=0, state="active"):
    return ("ST.feat.share.grants = { { id = 1, owner = 1, to = 2, kind = 'depot', key = 'D:truck@9,9', rights = '%s', state = '%s', from = %d, rent = 0, months = 0 } }; "
            "ST.feat.share.gone = {}" % (rights, state, frm))


def why(prop, at=10000, co=2):
    return run("return SIM.buildGuardWhy(%d, %s, %d, nil)" % (co, prop, at))


DEMOLISH = "{ toRemove = { 701 }, toAdd = {} }"
REBUILD = "{ toRemove = { 701 }, toAdd = { { fileName = 'x.con' } } }"
OWN = "{ toRemove = { 702 }, toAdd = {} }"
MINE_AND_STREET = "{ toRemove = { 702, 9999 }, toAdd = { {} } }"

print("who may demolish")
run(grant("u"))
check("a right to use only: a demolition of another company's construction is refused, naming its owner",
      "company 1 (Co1)" in str(why(DEMOLISH)), str(why(DEMOLISH)))
run("ST.feat.share.grants = {}")
check("no grant at all: refused", why(DEMOLISH) is not None)
check("its own construction, or something that is no construction: not looked at", why(OWN) is None and why(MINE_AND_STREET) is None)
run(grant("ub"))
check("the right to build: a demolition passes", why(DEMOLISH) is None)
check("  but not a build that also builds (a rebuild: the right is to demolish)", "does not cover building" in str(why(REBUILD)), str(why(REBUILD)))
check("no build lists at all: nothing to check", why("{}") is None and why("nil") is None)
check("the owner itself is never refused", why(DEMOLISH, 10000, 1) is None)

print("the state is only read for a build that touches another company's construction (review of 2026-12-15)")
run(grant("b", frm=0))
run("SHARECALLS = 0; local base = SIM.shareState; SIM.shareState = function() SHARECALLS = SHARECALLS + 1; return base() end")
why(OWN); why(MINE_AND_STREET); why("{ toRemove = {}, toAdd = { {} } }"); why("{}")
check("its own constructions, streets, nothing to remove: the state is not read at all", run("return SHARECALLS") == 0, str(run("return SHARECALLS")))
check("a construction of another company in the build: it is read", why(DEMOLISH) is None and run("return SHARECALLS") >= 1)
run("SIM.shareState = SIM.shareState; ST.opts = { grants = false }; ST.optsText = ''; SHARECALLS = 0")
check("  with the option off: still no guard", why(DEMOLISH) is None)
run("ST.opts = { grants = true }")
check("needCover: a state that does not cover the stamp refuses a demolition of another company's construction, and says why",
      run("SIM.stGuiAt = 5000; local w, stale = SIM.buildGuardWhy(2, { toRemove = { 701 }, toAdd = {} }, 10000, nil, true); SIM.stGuiAt = 10000; return stale == true and w ~= nil and w:find('not recent enough', 1, true) ~= nil") is True)
check("  not for its own constructions, nor without the demand, nor on a state that covers the stamp",
      run("SIM.stGuiAt = 5000; local w = SIM.buildGuardWhy(2, { toRemove = { 702 }, toAdd = {} }, 10000, nil, true); SIM.stGuiAt = 10000; return w") is None
      and run("SIM.stGuiAt = 5000; local w, stale = SIM.buildGuardWhy(2, { toRemove = { 701 }, toAdd = {} }, 10000, nil); SIM.stGuiAt = 10000; return stale") is None
      and run("local w, stale = SIM.buildGuardWhy(2, { toRemove = { 701 }, toAdd = {} }, 10000, nil, true); return stale") is None)
run("SIM.stGuiAt = 10000")

print("judged at the build's stamp")
run(grant("b", frm=12000))
check("a build stamped before the grant starts: refused", why(DEMOLISH, 11999) is not None)
check("  from its start: allowed", why(DEMOLISH, 12000) is None)
run("ST.feat.share.grants = {}; ST.feat.share.gone = { { owner = 1, to = 2, kind = 'depot', key = 'D:truck@9,9', rights = 'b', from = 0, till = 22000 } }")
check("a right taken back (its end noted for 22000): a build stamped before is allowed, the one stamped at the end refused",
      why(DEMOLISH, 21999) is None and why(DEMOLISH, 22000) is not None)
run(grant("b", frm=0))
check("a game whose state has not the end yet (the grant still active): the same answer for a build before the end", why(DEMOLISH, 21999) is None)

print("the options and the switches")
run(grant("b"))
run("ST.opts = { grants = false }; ST.optsText = ''")
check("the option grants off: no guard at all, as before the sharing system (review of 2026-12-08)", why(DEMOLISH) is None and why(REBUILD) is None)
run("ST.feat.share.grants = {}")
check("  and with no grant either", why(DEMOLISH) is None)
run(grant("b"))
run("ST.opts = { grants = true }")
run("ENV.MPFEVER_BUILDGUARD = '0'")
check("MPFEVER_BUILDGUARD=0 (the host's setting): no check", why(DEMOLISH) is None and why(REBUILD) is None and why("{ toRemove = { 701 }, toAdd = {} }", 0, 3) is None)
run("ENV.MPFEVER_BUILDGUARD = nil; ENV.MPFEVER_NOOWNERGUARD = '1'")
check("MPFEVER_NOOWNERGUARD=1: no check", why("{ toRemove = { 701 }, toAdd = { {} } }", 0, 3) is None)
run("ENV.MPFEVER_NOOWNERGUARD = nil; ENV.MPFEVER_NOBUILDGUARD = '1'; ST.feat.share.grants = {}")
check("MPFEVER_NOBUILDGUARD (per game) is no switch any more", why(DEMOLISH) is not None)
run("ENV.MPFEVER_NOBUILDGUARD = nil; R.CO.mode = 'shared'")
check("the shared mode (one company for everybody): no check", why(DEMOLISH) is None)
run("R.CO.mode = 'separate'; LOGS = {}; SIM.shareLogs = nil; SIM.shareWhyN = nil")
why(DEMOLISH)
check("no diagnostic line without MPFEVER_SHARELOG=1", run("return #LOGS") == 0, str(run("return #LOGS")))
run("ENV.MPFEVER_SHARELOG = '1'; SIM.shareLogs = nil; SIM.shareWhyN = nil")
why(DEMOLISH)
check("  with it, the check says what it looked at", run("return #LOGS") >= 1)
run("ENV.MPFEVER_SHARELOG = nil")

print("a replay waits for a state that covers its stamp (review of 2026-12-08: no margin taken on trust)")
def wait(at, frames=110):
    return run("G.frames = %d; return G.ownerWait({ co = 2, uid = 'w%d', at = %d, args = { { toRemove = { 701 }, toAdd = {} } } })" % (frames, at, at))
run(grant("b", frm=0) + "; SIM.stGuiAt = 10000; G.ownerWaitAt = nil")
check("a stamp within the margin of the interface's state: judged at once", wait(10000 + 1999) is False and wait(9000) is False)
check("a stamp the state is too old for: the replay waits", wait(10000 + 2000) is True)
check("  once the state is recent enough: judged", run("SIM.stGuiAt = 11000; return true") and wait(12000) is False)
run("SIM.stGuiAt = 10000; G.ownerWaitAt = nil")
check("  never more than 10 s (then refused for a demolition of another company's construction, logged)",
      wait(15000, 110) is True and wait(15000, 800) is False and "is refused" in str(run("return LOGS[#LOGS]")) and "judged on it" not in str(run("return LOGS[#LOGS]")))
check("  the replay that waited too long is refused on this game, once, and only if it touches another company's construction",
      run("G.ownerExpired = nil; G.ownerWaitAt = nil; SIM.stGuiAt = 10000; G.frames = 110; ST.feat.share.grants = {}; "
          "G.ownerWait({ co = 2, uid = 'e1', at = 15000, args = { { toRemove = { 701 }, toAdd = {} } } }); G.frames = 800; "
          "G.ownerWait({ co = 2, uid = 'e1', at = 15000, args = { { toRemove = { 701 }, toAdd = {} } } }); "
          "return G.ownerSkip({ co = 2, uid = 'e1', at = 15000, args = { { toRemove = { 701 }, toAdd = {} } } })") is True
      and run("return G.ownerExpired['e1']") is None
      and run(grant("b", frm=0) + "; G.ownerExpired = { e2 = true }; "
              "return G.ownerSkip({ co = 2, uid = 'e2', at = 15000, args = { { toRemove = { 701 }, toAdd = {} } } })") is True
      and run("G.ownerExpired = { e3 = true }; return G.ownerSkip({ co = 2, uid = 'e3', at = 15000, args = { { toRemove = { 702 }, toAdd = {} } } })") is False
      and run("SIM.stGuiAt = 14500; G.ownerExpired = nil; return G.ownerSkip({ co = 2, uid = 'e4', at = 15000, args = { { toRemove = { 701 }, toAdd = {} } } })") is False)
run("SIM.stGuiAt = 10000; G.ownerWaitAt = nil; G.ownerExpired = nil; G.frames = 110")
check("the simulation's own state never waits", run("SIM.stateObj = { get = function() return ST end }; local r = G.ownerWait({ co = 2, uid = 'x', at = 99999, args = { { toRemove = { 701 } } } }); SIM.stateObj = nil; return r") is False)
check("a build that removes nothing, or the option off: no wait",
      run("return G.ownerWait({ co = 2, uid = 'y', at = 99999, args = { { toRemove = {} } } })") is False
      and run("ST.opts = { grants = false }; local r = G.ownerWait({ co = 2, uid = 'z', at = 99999, args = { { toRemove = { 701 } } } }); ST.opts = { grants = true }; return r") is False)
check("the replay queue asks it before applying", "elseif due and G.ownerWait(a) then" in bridge)
check("the interface notes its state's game time", "SIM.stGui = st; SIM.stGuiAt = select(2, pcall(gameTime))" in bridge)
run("SIM.stGuiAt = 10000")

print("the line tool sees a use grant (review of 2026-12-08)")
check("shares.txt carries the use grants", '"use\\t" .. clean(k) .. "\\t" .. clean(c)' in bridge)
check("the interface reads them before the station rules", 'local uk, uco = line:match("^use" .. C.TAB' in ui and "U.useGrants = use" in ui)
fr = block(ui, "local function foreignRule(sg)")
check("foreignRule: a station or warehouse given in use is open for this company", 'if g and g[U.myCo] then return "open", 0, false end' in fr
      and "(U.useGrants and next(U.useGrants) ~= nil)" in fr)
L3 = lua52.LuaRuntime(unpack_returned_tuples=True)
L3.execute("""
C = { IO = io, DIR = '', BS = '', NL = string.char(10), TAB = string.char(9) }
U = { coMap = { [50] = 1 }, myCo = 2 }
R = { sgKey = function(sg) return 'c:st@1,1#0' end }
function ownerOf(e) return 50 end
U.stationRuleOf = function(key, co) return 'private', 0, true end
""" + fr.replace("local function foreignRule", "function foreignRule"))
check("  a private station of company 1 with no grant: private", L3.execute("U.useGrants = {}; return (foreignRule(7))") == "private")
check("  given in use to this company: open", L3.execute("U.useGrants = { ['station|c:st@1,1#0'] = { [2] = true } }; return (foreignRule(7))") == "open")
check("  given to another company: still private", L3.execute("U.useGrants = { ['station|c:st@1,1#0'] = { [3] = true } }; return (foreignRule(7))") == "private")

print("the replay of a native build, the script path, the builder's own game")
run(grant("b", frm=0))
check("G.ownerSkip: a demolition with the right is not skipped, one without is, and logged",
      run("return G.ownerSkip({ co = 2, uid = 'a1', at = 10000, args = { { toRemove = { 701 }, toAdd = {} } } })") is False
      and run("ST.feat.share.grants = {}; LOGS = {}; return G.ownerSkip({ co = 2, uid = 'a2', at = 10000, args = { { toRemove = { 701 }, toAdd = {} } } })") is True
      and "refused on every game" in str(run("return LOGS[#LOGS]")))
check("  it uses the build's own stamp",
      run("ST.feat.share.gone = { { owner = 1, to = 2, kind = 'depot', key = 'D:truck@9,9', rights = 'b', from = 0, till = 5000 } }; "
          "return G.ownerSkip({ co = 2, uid = 'a3', at = 4999, args = { { toRemove = { 701 }, toAdd = {} } } }) == false "
          "and G.ownerSkip({ co = 2, uid = 'a4', at = 5000, args = { { toRemove = { 701 }, toAdd = {} } } }) == true") is True)
check("a references table (a native build's translated entity) is resolved",
      run("ST.feat.share.gone = {}; return G.ownerSkip({ co = 2, uid = 'a5', at = 1, args = { { toRemove = { { __ref = 701 } }, toAdd = {} } } })") is True)
check("G.ownerSelf: the builder's own held build, judged as the others will",
      run("ST.feat.share.grants = {}; return G.ownerSelf({ toRemove = { 701 }, toAdd = {} }, 10000)") is not None
      and run(grant("b") + "; return G.ownerSelf({ toRemove = { 701 }, toAdd = {} }, 10000)") is None)

src_guard = block(bridge, "	-- companies mode, builds (sharing system, docs/SHARING-MAP.md section 11)", "\n\tend\n")
check("the script path (executeActionOnce) asks SIM.buildGuardWhy with the build's stamp and its references",
      "SIM.buildGuardWhy(a.co, a.args[1], a.at, bind)" in src_guard and 'a.fn == "makeWorldBuildProposalCmd"' in src_guard)
check("the vehicle guard's own check has the stamp too", "SIM.shareCheck(a.fn, i, e, a.co, owner, nil, a.at)" in bridge)
def click(copy="{ toRemove = { 701 }, toAdd = {} }", frames=110, failid="false", grant_code=None):
    if grant_code:
        run(grant_code)
    return run("NATIVE, SAY = {}, {}; G.frames = %d; G.failidOn = function() return %s end; G.toolCopy = { frame = 100, at = 'create', compact = %s }; "
               "return G.ownerSelfClick(7, 10000)" % (frames, failid, copy))


run("ST.feat.share.grants = {}; ST.feat.share.gone = {}")
check("G.ownerSelfClick: a build without the right is left out: dropped by the DLL, not kept, its player told",
      click() is True and run("return table.concat(NATIVE, ',')") == "dropid 7" and run("return G.toolCopy") is None and run("return #SAY") == 1)
check("  with the engine refusing the tool's command (failid): the held build is failed and released",
      click(failid="true") is True and run("return table.concat(NATIVE, ',')") == "failid 7,releaseid 7,nop")
check("  with the right: nothing is done", click(grant_code=grant("b")) is False and run("return #NATIVE") == 0 and run("return #SAY") == 0)
check("  a state that does not cover the build's stamp: the build is left out too, with its own message (review of 2026-12-15)",
      click(grant_code=grant("b") + "; SIM.stGuiAt = 5000") is True and run("return table.concat(NATIVE, ',')") == "dropid 7"
      and "not up to date enough" in str(run("return SAY[1]")))
check("  but not a build that only touches its own constructions",
      click(copy="{ toRemove = { 702 }, toAdd = {} }") is False and run("SIM.stGuiAt = 10000; return #NATIVE") == 0)
run("SIM.stGuiAt = 10000")
check("  a copy too old to be this build's: not judged", click(frames=400, grant_code="ST.feat.share.grants = {}") is False and run("return #NATIVE") == 0)
check("  a build that does not touch another company's construction: nothing", click(copy="{ toRemove = { 702 }, toAdd = {} }") is False)
cl = bridge[bridge.index("local okL, resL = pcall(G.ownerSelfClick, id,"):][:900]
check("the click asks it, for the held build and the one released at once, before anything is announced",
      "leftOut" in cl and cl.index("pcall(G.ownerSelfClick") < cl.index("elseif lead then")
      and bridge.index("pcall(G.ownerSelfClick, id,") < bridge.index('send("nat_pending", { origin = G.me, at = now, id = id, lead = true })'))
check("a scripted build (the autotests' deferredSend) is judged at its stamp the same way, from the proposal's constructionsToRemove",
      "pr.constructionsToRemove" in bridge and "pr.toRemove" in bridge and "autotest build left out here before it was sent" in bridge)
check("the release of a held build asks nothing more (G.restale is not the place: a build released at once never goes through it)",
      "G.ownerSelf" not in bridge[bridge.index("G.restaleBody = function(r, at)"):][:600])
check("MPFEVER_NOBUILDGUARD is read nowhere", "NOBUILDGUARD" not in bridge)

print("the real bulldozer (review of 2026-12-08: it could not pick a granted depot)")
nat = open(os.path.join(HERE, "..", "native", "mpfever_native.cpp"), encoding="utf-8").read().replace("\r\n", "\n")
on = block(bridge, "G.openNet = function(reg, me)")
check("the mod writes bull_net.txt with the constructions given with b alone (not the open tracks and roads)",
      'C.IO.open(C.DIR .. BS .. "bull_net.txt", "wb")' in on and "for _, e in ipairs(grantIds or {}) do bull[#bull + 1] = e end" in on)
check("the native module reads it with open_net.txt", "LoadOpenNet(); LoadBullNet(); }" in nat and 'PathOf(path, "bull_net.txt");' in nat)
bf = nat[nat.index("static bool BullFilterDetour(u64 filter, i32 entity)"):]
bf = bf[:bf.index("\n}\n") + 3]
check("the bulldozer's filter lets the other companies' players in for a bull_net entity only, on the interface's thread",
      "InBullNet(entity)" in bf and "GetCurrentThreadId() == g_mainTid" in bf and "g_bullAcceptOrig(filter, entity)" in bf)
pb = nat[nat.index("static void BullPutBack()"):]
pb = pb[:pb.index("\n}\n") + 3]
check("  its copy of the list is in static memory, never on the stack (review of 2026-12-15)",
      "static i32 g_bullList[" in nat and "i32 list[" not in bf and "g_bullList" in bf and "(u64)g_bullList" in bf)
check("  the engine's three fields are kept and put back as the call returns",
      "v[0] = g_bullSaved.b0; v[1] = g_bullSaved.e0; v[2] = g_bullSaved.c0;" in pb and bf.index("bool r = g_bullAcceptOrig") < bf.rindex("BullPutBack();"))
check("  and, should the engine have thrown through the call, before anything else at the next one (interface's thread only)",
      bf.index("GetCurrentThreadId() == g_mainTid") < bf.index("BullPutBack();") < bf.index("InBullNet(entity)")
      and "g_bullSaved.v = v;" in bf)
bp = nat[nat.index("static bool BullPickDetour("):]
bp = bp[:bp.index("\n}\n") + 3]
check("the bulldozer's pick gets the other companies' players for a bull_net entity only, on the interface's thread",
      "InBullNet(*(const i32*)ent)" in bp and "GetCurrentThreadId() == g_mainTid" in bp and "(u64)v2" in bp)
check("  its call found by its place in the bulldozer's Step", "4C 8D 8E 60 0A 00 00 4D 8B 07 48 8B 56 30 48 8B 4C 24 60 E8" in nat)
check("  installed with the open tracks, off with MPFEVER_NOBULLGRANT=1", "if (g_layout) InstallBullGrant();" in nat and '"MPFEVER_NOBULLGRANT"' in nat)
scen = bridge
if os.path.exists(os.path.join(CONTENT, "mpfever_autotest.lua")):   # (the scenarios' own file, once they leave the bridge)
    scen += read("mpfever_autotest.lua")
gn = block(bridge, "G.grantsOn = function()") + block(bridge, "G.grantBSig = function(me)") + block(bridge, "G.grantNet = function(me)")
L4 = lua52.LuaRuntime(unpack_returned_tuples=True)
L4.execute("""
LOGS = {}
function log(s) LOGS[#LOGS + 1] = s end
EXISTS, CONS = {}, { [701] = { 801 } }
G = { frames = 100, featSt = { opts = { grants = true }, feat = { share = { grants = { { id = 1, owner = 1, to = 2, kind = 'depot', key = 'K', rights = 'b', state = 'active' } } } } } }
F = { on = function(o, id) return type(o) == 'table' and o[id] == true end, parse = function(t) return { grants = t:find('grants=1', 1, true) ~= nil } end }
E = { depotKey = function(e) return 'K' end, isWarehouseFile = function() return false end, stationEntities = function() return {} end }
C = { feat = function() return F end, eco = function() return E end }
R = { entitiesWith = function(k)
        local t = {}
        if k == 'CONSTRUCTION' then for e in pairs(CONS) do t[#t + 1] = e end table.sort(t) end
        return t
      end, sgKey = function() return nil end }
api = { engine = { getComponent = function(e, c) local d = CONS[e]; if not d then return nil end return { depots = d, fileName = 'x' } end,
                   entityExists = function(e) return EXISTS[e] ~= false end },
        type = { ComponentType = { CONSTRUCTION = 1 } } }
""" + gn)
def granted():
    return L4.execute("local ids, sig = G.grantNet({ id = 2 }); return ids and table.concat(ids, ',') or 'nil', sig")
check("the grants given to this company open the bulldozer's list while the option is on",
      tuple(granted()) == ("701,801", "1depot") and L4.execute("return G.grantBSig({ id = 2 })") == "1")
L4.execute("G.featSt.opts = { grants = false }; G.featSt.optsText = ''")
check("  nothing while the option grants is off, though the savegame keeps the grants (review of 2026-12-15)",
      tuple(granted()) == ("nil", "") and L4.execute("return G.grantBSig({ id = 2 })") == "")
L4.execute("G.featSt.opts = nil; G.featSt.optsText = 'grants=1'")
check("  the option read from the session's text too, as the guard reads it", tuple(granted()) == ("701,801", "1depot"))
L4.execute("G.featSt.opts = { grants = true }; G.frames = 200; CONS = { [703] = { 803 } }")
check("  the list is kept for 3 minutes while what it lists stands", tuple(granted()) == ("701,801", "1depot"))
L4.execute("EXISTS[801] = false; CONS = { [702] = { 802 } }")
check("  a depot that was rebuilt (a new entity): the cache is dropped, the list made again at once", tuple(granted()) == ("702,802", "1depot"))
check("the French message of a cancelled build is UTF-8, not twice encoded (review of 2026-12-15)",
      "\u00c3" not in bridge and "a \u00e9t\u00e9 annul\u00e9e : vous n'avez pas" in bridge)
for name in sorted(os.listdir(CONTENT)):
    if name.endswith(".lua"):
        check("  no double-encoded text in " + name, "\u00c3\u00a9" not in read(name) and "\u00c3\u00a8" not in read(name))
check("the bulldozer's list is written again as soon as the rights b given to this company change",
      "local bSig = G.grantBSig(c)" in bridge and "or bSig ~= G.grantBSeen) then" in bridge and "G.grantBSig = function(me)" in bridge)
check("ownertest mode 9 counts a person's steps in seconds", "os.clock() - sinceClock > s.secs" in scen)

print("the stations' and depots' combo while the option is off")
check("the old combo stays unless the option grants is on", "U.oldShareCombo = function() return U.OLD_SHARE_COMBO or not U.shareGrantsOn() end" in ui
      and "if rule and p.shareEdit and U.oldShareCombo() then" in ui and "if p.depotEdit and U.oldShareCombo() then" in ui)
check("the sharing page's file is not trusted while the option is off", 'if not U.shareGrantsOn() then U.shareObjM, U.shareObjMod, U.shareObjTxt = nil, nil, ""; return "" end' in ui)
ug = block(ui, "U.shareGrantsOn = function()")
L2 = lua52.LuaRuntime(unpack_returned_tuples=True)
L2.execute("""
U = { status = { opts = "grants=1" } }
FV = { on = function(map, id) return map[id] == true end }
U.featView = function(st) return FV, { grants = st.opts:find("grants=1", 1, true) ~= nil } end
""" + ug)
check("U.shareGrantsOn: from the session's options", L2.execute("return U.shareGrantsOn()") is True
      and L2.execute("U.status = { opts = '' }; return U.shareGrantsOn()") is False
      and L2.execute("U.status = nil; return U.shareGrantsOn()") is False
      and L2.execute("U.status = { opts = 'grants=1' }; U.featOff = true; return U.shareGrantsOn()") is False)

print()
if failures:
    print("FAILED: %d check(s)" % len(failures))
    for f in failures:
        print("  - " + f)
    sys.exit(1)
print("all checks passed")
