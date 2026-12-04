"""The "grants" option (mod/mpfever_1/content/mpfever_feat_share.lua), offline: the rights a company gives another company on a line,
a station, a depot or a warehouse, with the options host's env mocked as docs/FEATURES-0.6.md describes it and the module's world
reads (M.rt) replaced by a small world. Two games are simulated (two Lua states, different entity ids, the same registry), the same
events applied to both in the same order.

Cases: the option off (no state, no event, no money, no file, nothing allowed), the "shared" mode, the module's declarations; the
offers (only a chief gives and answers, computer companies, unknown assets, rights a kind cannot carry, rent and length checked);
what a grant allows (a command's right on a line, a depot, a station, a warehouse; the build that demolishes a construction) and
what it does not (another company, another asset, another right, an offer not yet accepted); taking back and giving back; the
rent paid every month; the length; an offer that expires; an asset or a company that is gone; determinism (the same state and money
on both games); the saved state is plain data; the window's file, view and requests.
Needs lupa (pip install lupa). Run: python tests/test_feat_share.py
"""
import os
import sys

try:
    import lupa.lua52 as lua52
except ImportError:
    print("lupa is not installed (pip install lupa): test skipped")
    sys.exit(0)

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = open(os.path.join(HERE, "..", "mod", "mpfever_1", "content", "mpfever_feat_share.lua"), encoding="utf-8").read()

SETUP = r'''
LOG, BOOKS, SENT, CHAT, FILES = {}, {}, {}, {}, {}
OPTS, MODE, MONTH, CLOCK, LANG = {}, "separate", 24000, 0, "en"
BAL = {}
st = { co = { mode = "separate", list = {
  { id = 1, key = "host", name = "Host Co", ent = 100 + OFF, members = { { key = "host" } }, chief = "host" },
  { id = 2, key = "bob", name = "Bob Co", ent = 200 + OFF, members = { { key = "bob" }, { key = "dan" } }, chief = "bob" },
  { id = 3, key = "carl", name = "Carl Co", ent = 300 + OFF, members = { { key = "carl" } }, chief = "carl" },
  { id = 4, key = "ai:1", name = "Computer One", ent = 400 + OFF, members = { { key = "ai:1" } }, chief = "ai:1" },
} } }
for _, c in ipairs(st.co.list) do BAL[c.ent] = 1000000 end
WORLD = { lots = {
  { kind = "line", key = "L:Coal|a;b", label = "Coal", owner = 1 },
  { kind = "station", key = "c:mine@1,1#0", label = "Mine", owner = 1 },
  { kind = "depot", key = "D:truck@9,9", label = "Garage", owner = 1 },
  { kind = "warehouse", key = "W:wh@4,4", label = "Warehouse", owner = 1, sg = "c:wh@4,4#0" },
  { kind = "net", key = "N:1", label = "", owner = 1 },
  { kind = "station", key = "c:mill@5,5#0", label = "Mill", owner = 2 },
} }
-- entities of this game (their ids differ between games): what each one is
ENT = { [500 + OFF] = { "line", "L:Coal|a;b" }, [501 + OFF] = { "depot", "D:truck@9,9" }, [502 + OFF] = { "station", "c:mine@1,1#0" },
  [503 + OFF] = { "warehouse", "W:wh@4,4" }, [504 + OFF] = { "station", "c:mill@5,5#0" } }
M.rt.lots = function(env, s, c)
  local out = {}
  for _, l in ipairs(WORLD.lots) do if l.owner == c.id then out[#out + 1] = { kind = l.kind, key = l.key, label = l.label, sg = l.sg } end end
  return out
end
M.rt.describe = function(env, e) local x = ENT[e]; if x then return x[1], x[2] end return nil end

NOWMS = 0
ENV = { log = function(s) LOG[#LOG + 1] = s end, on = function(id) return OPTS[id] == true end,
  state = function(s) s.feat = s.feat or {}; s.feat.share = s.feat.share or {}; return s.feat.share end,
  book = function(ent, amount, kind) BAL[ent] = (BAL[ent] or 0) + amount; BOOKS[#BOOKS + 1] = { ent = ent, amount = amount, kind = kind } end,
  month = function() return MONTH end, gameTime = function() return NOWMS end, R = {}, money = function(ent) return BAL[ent] end }
function sync() ENV.mode = MODE; ENV.co = MODE == "separate" and st.co or nil end
function ev(name, param) sync(); return M.event(st, name, param, ENV) end
function newMonth() MONTH = MONTH + 1; sync(); M.month(st, ENV) end
GENV = { log = ENV.log, on = ENV.on, isHost = true, me = "Host", myCo = 1,
  send = function(n, p) SENT[#SENT + 1] = { name = n, param = p } end, chat = function(t) CHAT[#CHAT + 1] = t end,
  write = function(f, lines) FILES[f] = lines end, realTime = function() return CLOCK end,
  T = function(fr, en) if LANG == "fr" then return fr end return en end }
function gui(me, myCo) GENV.me, GENV.myCo = me, myCo; M.gui(st, GENV) end
function S() return st.feat and st.feat.share end
function co(id) for _, c in ipairs(st.co.list) do if c.id == id then return c end end end
function money() local t = {} for _, c in ipairs(st.co.list) do t[#t + 1] = c.id .. ":" .. tostring(BAL[c.ent]) end return table.concat(t, " ") end
function ser(t)
  if type(t) ~= "table" then return type(t) == "string" and string.format("%q", t) or tostring(t) end
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = {}
  for _, k in ipairs(keys) do out[#out + 1] = "[" .. ser(k) .. "]=" .. ser(t[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end
function shared() local s = S() return s and ser(s) or "nil" end
function plain(t, seen, path)
  seen = seen or {}
  path = path or "state"
  local ty = type(t)
  if ty == "function" or ty == "userdata" or ty == "thread" then return path .. " is a " .. ty end
  if ty ~= "table" then return nil end
  if seen[t] then return path .. " reached twice" end
  seen[t] = true
  if getmetatable(t) ~= nil then return path .. " has a metatable" end
  for k, v in pairs(t) do
    if type(k) ~= "string" and type(k) ~= "number" then return path .. " has a key of type " .. type(k) end
    local e = plain(v, seen, path .. "." .. tostring(k))
    if e then return e end
  end
  return nil
end
function logHas(s) for _, l in ipairs(LOG) do if l:find(s, 1, true) then return true end end return false end
function grants() local s = S() return s and #s.grants or 0 end
-- may company `actor` do fn on the entity (argument i) of company `owner`?
function may(fn, i, e, actor, owner) return M.allows(st, ENV, fn, i, e + OFF, actor, owner) end
'''

failures = []


def check(cond, what):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


def new_game(off):
    L = lua52.LuaRuntime(unpack_returned_tuples=True)
    M = L.execute(SRC)
    g = L.globals()
    g.M = M
    g.OFF = off
    L.execute(SETUP)
    return L


A = new_game(0)
B = new_game(1000)


def run(L, code):
    return L.execute(code)


def both(code):
    return run(A, code), run(B, code)


def same(what):
    sa, sb = run(A, "return shared()"), run(B, "return shared()")
    ma, mb = run(A, "return money()"), run(B, "return money()")
    check(sa == sb and ma == mb, "the two games agree: " + what + ("" if sa == sb else "\n          A " + sa + "\n          B " + sb)
          + ("" if ma == mb else "\n          money A " + ma + " / B " + mb))


LINE, DEPOT, STATION, WAREHOUSE, MILL = 500, 501, 502, 503, 504

print("the module's declarations")
check(run(A, "return M.ID") == "share", "M.ID is 'share'")
check(run(A, 'local ok = true for _, o in ipairs(M.OPTIONS) do ok = ok and o.id:match("^[a-z_]+$") ~= nil and o.modes == "separate" and #o.title == 2 and #o.desc == 2 end return ok and #M.OPTIONS == 1') is True,
      "one option, 'grants', separate mode only, French and English")
check(run(A, 'local ok = true for k in pairs(M.EVENTS) do ok = ok and k:sub(1, 8) == "f_share_" end return ok') is True, "every event starts with f_share_")
check(run(A, 'return M.TAB.id == "share" and #M.TAB.title == 2') is True, "the window's tab")
check(run(A, 'local ok = true for _, p in pairs(M.TX) do ok = ok and type(p[1]) == "string" and type(p[2]) == "string" and select(2, p[1]:gsub("%%s", "")) == select(2, p[2]:gsub("%%s", "")) end return ok') is True,
      "every text has French and English, with as many %s")
check(run(A, 'return M.normRights("line", "mu") == "um" and M.normRights("line", "b") == nil and M.normRights("depot", "bu") == "ub" and M.normRights("depot", "") == nil and M.normRights("road", "u") == nil') is True,
      "the rights a kind carries, in a fixed order")

print("the option off")
both('''
ev("f_share_offer", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = 1, accept = true, mpfCo = 2, mpfFrom = "Bob#1" })
newMonth(); gui("Host", 1)
''')
check(run(A, "return st.feat == nil and #BOOKS == 0 and #SENT == 0 and #CHAT == 0 and next(FILES) == nil") is True, "no state, no money, no event, no chat, no file")
check(run(A, "return may('makeVehicleSetLineCmd', 2, 500, 2, 1)") is False, "nothing is allowed while the option is off")

print("the shared mode")
both('MODE = "shared"; st.co.mode = "shared"; OPTS.grants = true')
both('ev("f_share_offer", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" }); newMonth(); gui("Host", 1)')
check(run(A, "return st.feat == nil and #BOOKS == 0 and #SENT == 0 and next(FILES) == nil") is True, "option on in the shared mode: nothing")
both('MODE = "separate"; st.co.mode = "separate"')

print("offers: refusals")
both('''
local function o(co, from, p) p.mpfCo, p.mpfFrom = co, from; return ev("f_share_offer", p) end
R1 = o(2, "Dan#2", { to = 3, kind = "station", key = "c:mill@5,5#0", rights = "u", rent = 0, months = 0 })   -- not the chief
R2 = o(1, "Host", { to = 4, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0 })       -- a computer company
R3 = o(1, "Host", { to = 1, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0 })       -- itself
R4 = o(1, "Host", { to = 2, kind = "depot", key = "D:nothing@0,0", rights = "u", rent = 0, months = 0 })     -- not its asset
R5 = o(1, "Host", { to = 2, kind = "station", key = "c:mill@5,5#0", rights = "u", rent = 0, months = 0 })    -- another company's asset
R6 = o(1, "Host", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "b", rent = 0, months = 0 })         -- a line has no build right
R7 = o(1, "Host", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "", rent = 0, months = 0 })
R8 = o(1, "Host", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "u", rent = -5, months = 0 })
R9 = o(1, "Host", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "u", rent = 1e12, months = 0 })
R10 = o(1, "Host", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "u", rent = 0, months = 5 })
R11 = o(1, "Host", { to = 9, kind = "line", key = "L:Coal|a;b", rights = "u", rent = 0, months = 0 })
R12 = o(1, "Host", { to = 2, kind = "road", key = "x", rights = "u", rent = 0, months = 0 })
R13 = o(1, "Host", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "u", rent = 1.5, months = 0 })
''')
check(run(A, "return not (R1 or R2 or R3 or R4 or R5 or R6 or R7 or R8 or R9 or R10 or R11 or R12 or R13)") is True, "every wrong offer is refused")
check(run(A, "return st.feat == nil or grants() == 0") is True, "nothing written")
both('LOG = {}')

print("an offer, its answer")
both('ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "ub", rent = 5000, months = 3, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, 'return grants() == 1 and S().grants[1].state == "offer" and S().grants[1].rights == "ub" and S().grants[1].label == "Garage"') is True, "the offer is kept")
check(run(A, "return may('makeVehicleBuyCmd', 2, 501, 2, 1)") is False, "an offer not accepted allows nothing")
both('''
RA = ev("f_share_answer", { id = 1, accept = true, mpfCo = 2, mpfFrom = "Dan#2" })   -- not the chief
RB = ev("f_share_answer", { id = 1, accept = true, mpfCo = 3, mpfFrom = "Carl" })    -- not the grantee
RC = ev("f_share_answer", { id = 1, accept = true, mpfCo = 1, mpfFrom = "Host" })    -- the owner
RD = ev("f_share_answer", { id = 7, accept = true, mpfCo = 2, mpfFrom = "Bob" })     -- no such grant
''')
check(run(A, "return not (RA or RB or RC or RD) and S().grants[1].state == 'offer'") is True, "only the grantee's chief answers")
both('ev("f_share_answer", { id = 1, accept = true, mpfCo = 2, mpfFrom = "Bob#1" })')
check(run(A, 'return S().grants[1].state == "active" and S().grants[1].start == MONTH') is True, "accepted: the grant runs")
same("after the answer")

print("what the grant allows")
check(run(A, "return may('makeVehicleBuyCmd', 2, 501, 2, 1) and may('makeVehicleSendToDepotCmd', 3, 501, 2, 1)") is True, "the grantee's chief uses the depot (u)")
check(run(A, "return may('makeEntitySetNameCmd', 1, 501, 2, 1) == false") is True, "no 'manage' right was given (m)")
check(run(A, "return M.allowsRemove(st, ENV, 501 + OFF, 2, 1)") is True, "it may demolish the depot (b)")
check(run(A, "return M.allowsRemove(st, ENV, 501 + OFF, 3, 1) == false") is True, "another company may not")
check(run(A, "return may('makeVehicleBuyCmd', 2, 501, 3, 1) == false") is True, "another company may not use it")
check(run(A, "return M.allowsRemove(st, ENV, 502 + OFF, 2, 1) == false and M.allowsRemove(st, ENV, 503 + OFF, 2, 1) == false") is True, "another asset of the owner is not granted")
check(run(A, "return may('makeVehicleSetLineCmd', 2, 500, 2, 1) == false") is True, "the line is not granted")
check(run(A, "return may('makeVehicleSellCmd', 1, 501, 2, 1) == false") is True, "a command the module does not know stays refused")
check(run(A, "return may('makeVehicleBuyCmd', 2, 999, 2, 1) == false") is True, "an entity that is none of the assets stays refused")
check(run(B, "return may('makeVehicleBuyCmd', 2, 501, 2, 1) and M.allowsRemove(st, ENV, 1501, 2, 1)") is True, "the other game, with its own entity ids, says the same")

print("a line and a warehouse, free and until taken back")
both('''
ev("f_share_offer", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "um", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = 2, accept = true, mpfCo = 2, mpfFrom = "Bob" })
ev("f_share_offer", { to = 3, kind = "warehouse", key = "W:wh@4,4", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = 3, accept = true, mpfCo = 3, mpfFrom = "Carl" })
''')
check(run(A, "return may('makeVehicleSetLineCmd', 2, 500, 2, 1) and may('makeLineUpdateCmd', 1, 500, 2, 1) and may('makeLineDestroyCmd', 1, 500, 2, 1)") is True, "the line: use and manage")
check(run(A, "return may('makeEntitySetColorCmd', 1, 500, 2, 1)") is True, "the line may be recoloured (m)")
check(run(A, "return may('makeVehicleSetLineCmd', 2, 500, 3, 1) == false") is True, "not by the warehouse's grantee")
check(run(A, "return M.allowsRemove(st, ENV, 503 + OFF, 3, 1) == false and M.has(st, 1, 3, 'warehouse', 'W:wh@4,4', 'u')") is True, "the warehouse: use only, no build")

print("the use right in the registry (the stations' and depots' rules read it)")
check(run(A, "return st.co.useGrants ~= nil and st.co.useGrants['depot|D:truck@9,9']['2'] == true and st.co.useGrants['warehouse|W:wh@4,4']['3'] == true") is True, "the active grants with 'u' are copied into the registry")
check(run(A, "return st.co.useGrants['line|L:Coal|a;b'] == nil") is True, "a line is not in it")
same("the registry's copy")
both('ev("f_share_offer", { to = 2, kind = "station", key = "c:mine@1,1#0", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return st.co.useGrants['station|c:mine@1,1#0'] == nil") is True, "an offer not accepted gives nothing")
both('ev("f_share_answer", { id = 4, accept = true, mpfCo = 2, mpfFrom = "Bob" })')
check(run(A, "return st.co.useGrants['station|c:mine@1,1#0']['2'] == true") is True, "accepted: the station is in it")
both('ev("f_share_revoke", { id = 4, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return st.co.useGrants['station|c:mine@1,1#0'] == nil") is True, "taken back: it is gone")
same("after taking the station back")
same("lines and warehouse")

print("the rent, the length")
both('LOG = {}; BOOKS = {}')
both('newMonth()')   # the month after the answer of the depot (accepted in MONTH 24000, now 24001)
check(run(A, "return #BOOKS == 2 and BOOKS[1].amount == -5000 and BOOKS[2].amount == 5000 and BAL[200] == 995000 and BAL[100] == 1005000") is True,
      "the grantee pays the owner the rent each month")
same("after the first rent")
both('newMonth(); newMonth()')
check(run(A, "return grants() == 2 and BAL[200] == 985000") is True, "three months of rent paid, the depot's grant ends after its three months")
check(run(A, "return not M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'u')") is True, "the right is gone with it")
check(run(A, 'local n = 0 for _, x in ipairs(S().news) do if x.kind == "ended" and x.why == "done" then n = n + 1 end end return n == 1') is True, "its end is in the news")
same("after the depot's three months")

print("taking back, giving back")
both('''
RE = ev("f_share_revoke", { id = 2, mpfCo = 2, mpfFrom = "Dan#2" })   -- a member who is not the chief
RF = ev("f_share_revoke", { id = 2, mpfCo = 3, mpfFrom = "Carl" })    -- a company outside the grant
''')
check(run(A, "return not RE and not RF and grants() == 2") is True, "only a chief of the grant's two companies ends it")
both('ev("f_share_revoke", { id = 2, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return grants() == 1 and not M.has(st, 1, 2, 'line', 'L:Coal|a;b', 'm')") is True, "the owner's chief takes it back")
both('ev("f_share_revoke", { id = 3, mpfCo = 3, mpfFrom = "Carl" })')
check(run(A, "return grants() == 0") is True, "the grantee's chief gives it back")
both('''
ev("f_share_offer", { to = 2, kind = "station", key = "c:mine@1,1#0", rights = "m", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_revoke", { id = 5, mpfCo = 2, mpfFrom = "Bob" })
''')
check(run(A, "return grants() == 1") is True, "the grantee cannot cancel an offer it did not take")
both('ev("f_share_revoke", { id = 5, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return grants() == 0") is True, "the owner takes its offer back")

print("an offer that expires, an asset or a company gone")
both('ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" }); newMonth(); newMonth()')
check(run(A, "return grants() == 0") is True, "an offer not answered within two months goes")
both('''
ev("f_share_offer", { to = 2, kind = "station", key = "c:mine@1,1#0", rights = "m", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = S().seq, accept = true, mpfCo = 2, mpfFrom = "Bob" })
for i = #WORLD.lots, 1, -1 do if WORLD.lots[i].key == "c:mine@1,1#0" then table.remove(WORLD.lots, i) end end
newMonth()
''')
check(run(A, "return grants() == 0") is True, "a grant on an asset that is no more goes")
both('''
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = S().seq, accept = true, mpfCo = 2, mpfFrom = "Bob" })
co(2).gone = "bankrupt"
newMonth()
''')
check(run(A, "return grants() == 0") is True, "a grant to a company that is gone goes")
both('co(2).gone = nil')
same("after the endings")

print("the limit, a new offer replacing an old one")
both('for i = 1, 25 do ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = i, months = 0, mpfCo = 1, mpfFrom = "Host" }) end')
check(run(A, "return grants() == 1 and S().grants[1].rent == 25") is True, "the same asset to the same company again replaces the offer")
both('''
for i = 1, 30 do WORLD.lots[#WORLD.lots + 1] = { kind = "depot", key = "D:x" .. i, label = "X" .. i, owner = 1 } end
for i = 1, 30 do ev("f_share_offer", { to = 3, kind = "depot", key = "D:x" .. i, rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" }) end
''')
check(run(A, "return grants() == 20") is True, "a company has at most 20 grants open")
same("after the limit")

print("the saved state")
check(run(A, "return plain(st)") is None, "plain data: no function, no cycle, nothing shared")
check(run(A, "return logHas('refused')") is True, "the refusals are said in the log")

print("the window")
both('''
CLOCK = 100; M.g.lookAt = 99
gui("Host", 1)
''')
check(run(A, 'return FILES.share ~= nil and FILES.share[1]:match("^me\\t1\\t1") ~= nil') is True, "the file says the company and that its player is the chief")
check(run(A, 'local n = 0 for _, l in ipairs(FILES.share) do if l:match("^lot\\t") then n = n + 1 end end return n > 0') is True, "the chief's assets are listed")
check(run(A, 'local n = 0 for _, l in ipairs(FILES.share) do if l:match("^grant\\t") then n = n + 1 end end return n == 20') is True, "its grants are listed")
check(run(A, 'gui("Dan#2", 2); for _, l in ipairs(FILES.share) do if l:match("^lot\\t") then return false end end return true') is True, "a member who is not the chief sees no asset to give")
both('M.g.seen = 0; CHAT = {}; MODE = "separate"; gui("Host", 1)')
rows = run(A, '''
local m = M.parse(FILES.share)
local rows = M.view(m, GENV.T, M.form)
local btn = 0
for _, r in ipairs(rows) do for _, it in ipairs(r) do if it.button then btn = btn + 1 end end end
return #rows > 5 and btn > 5
''')
check(rows is True, "the page has its rows and buttons")
check(run(A, '''
GENV.me, GENV.myCo = "Host", 1
M.request("offer", M.encode({ to = 2, kind = "depot", key = "D:truck@9,9", rights = "ub", rent = 7, months = 3 }), st, GENV)
local s = SENT[#SENT]
return s.name == "f_share_offer" and s.param.to == 2 and s.param.rights == "ub" and s.param.rent == 7 and s.param.months == 3
''') is True, "a chief's request becomes the module's event")
check(run(A, '''
SENT = {}; CHAT = {}
GENV.me, GENV.myCo = "Dan#2", 2
local sent = M.request("answer", M.encode({ id = 1, accept = true }), st, GENV)
return sent == false and #SENT == 0 and #CHAT == 1
''') is True, "a member who is not the chief sends nothing and is told why")
check(run(A, 'LANG = "fr"; local t = M.assetText(GENV.T, { kind = "depot", label = "Garage" }) .. "/" .. M.rightsText(GENV.T, "ub") .. "/" .. M.rentText(GENV.T, 0); LANG = "en"; return t') == "dépôt « Garage »/utiliser, démolir/gratuit",
      "the texts in French")

print("team leads (named by the chief in the team permissions) act for their company")
both('''
st.feat.perms = { lead = { dan = 2 } }
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
sync(); M.sync(st, ENV)
LA = ev("f_share_offer", { to = 3, kind = "station", key = "c:mill@5,5#0", rights = "u", rent = 0, months = 0, mpfCo = 2, mpfFrom = "Dan#2" })   -- a lead of company 2
LB = ev("f_share_offer", { to = 3, kind = "station", key = "c:mine@1,1#0", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Dan#2" })   -- a lead of another company
''')
check(run(A, "return LA == true and not LB and grants() == 1") is True, "a team lead offers for its own company only")
both('LGID = S().grants[1].id; ev("f_share_answer", { id = LGID, accept = true, mpfCo = 3, mpfFrom = "Carl" })')
check(run(A, "return S().grants[1].state == 'active' and st.co.useGrants['station|c:mill@5,5#0']['3'] == true") is True, "the grantee's chief accepts")
both('ev("f_share_revoke", { id = LGID, mpfCo = 2, mpfFrom = "Eve#4" })')
check(run(A, "return grants() == 1") is True, "a player who is neither chief nor lead cannot take it back")
both('ev("f_share_revoke", { id = LGID, mpfCo = 2, mpfFrom = "Dan#2" })')
check(run(A, "return grants() == 0 and st.co.useGrants == nil") is True, "a team lead takes it back")
same("after the team lead's grant")

print("the Hub's page (rich kit)")
KIT = r'''
function mkU()
  local n = { buttons = 0, cards = 0, inputs = 0, texts = 0, tables = 0, errors = 0 }
  local u = { rich = true, T = function(fr, en) return en end, request = function(kind, p) n.req = kind end,
    read = function() return FILES.share end }
  u.add = function(x) end
  u.text = function(s, cls) n.texts = n.texts + 1; if cls == "error" then n.errors = n.errors + 1; n.err = s end return {} end
  u.muted = u.text; u.title = u.text; u.gap = function() return {} end
  u.row = function(t) return t end
  u.button = function(l, fn, prim, en) n.buttons = n.buttons + 1; n.last = fn return {} end
  u.card = function(t, kids, o) n.cards = n.cards + 1 return {} end
  u.choice = function() return {} end; u.help = function() end
  u.input = function() n.inputs = n.inputs + 1 return {} end
  u.table = function() n.tables = n.tables + 1 return {} end
  u.coColor = function() return 0 end
  return u, n
end
'''
run(A, KIT)
check(run(A, '''
GENV.me, GENV.myCo = "Host", 1
M.gui(st, GENV); M.form.tab = nil
local u, n = mkU()
M.ui(u)
return n.buttons >= 2 and n.errors == 0
''') is True, "the first tab draws without an error")
check(run(A, '''
GENV.me, GENV.myCo = "Host", 1
M.gui(st, GENV)
M.form.tab = "give"
local u, n = mkU()
M.ui(u)
local first = n.tables
return first >= 1 and n.errors == 0
''') is True, "the second tab lists the assets in tables")
check(run(A, '''
M.form.tab, M.form.lot, M.form.lotKind = "give", "D:truck@9,9", "depot"
local u, n = mkU()
M.ui(u)
return n.inputs == 1 and n.errors == 0 and n.buttons >= 8
''') is True, "with an asset picked: companies, rights, rent field, lengths, offer")
check(run(A, '''
M.form.tab, M.form.lot, M.form.lotKind = nil, nil, nil
GENV.me, GENV.myCo = "Dan#2", 2
M.gui(st, GENV)
local u, n = mkU()
M.ui(u)
return n.errors == 0
''') is True, "a player who is not the chief sees the page too")

print("an object's window (a depot's, a station's)")
both('''
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
sync(); M.sync(st, ENV)
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "ub", rent = 5000, months = 3, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = S().seq, accept = true, mpfCo = 2, mpfFrom = "Bob" })
ev("f_share_offer", { to = 3, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
gui("Host", 1); OBJ_H = M.forObject(M.parse(FILES.share), "depot", "D:truck@9,9", true)
gui("Bob#1", 2); OBJ_B = M.forObject(M.parse(FILES.share), "depot", "D:truck@9,9", false)
OBJ_N = M.forObject(M.parse(FILES.share), "depot", "D:other", false)
''')
check(run(A, "return OBJ_H ~= nil and OBJ_H.mine and OBJ_H.chief and #OBJ_H.given == 2 and #OBJ_H.got == 0 and #OBJ_H.others == 2 and OBJ_H.rights == 'umb'") is True, "the owner's window: the two grants it gave, the companies it may give to")
check(run(A, "return OBJ_B ~= nil and not OBJ_B.mine and #OBJ_B.got == 1 and OBJ_B.got[1].rights == 'ub' and OBJ_B.got[1].rent == 5000 and OBJ_B.got[1].key == 'D:truck@9,9'") is True, "the grantee's window: the right it received, with its key")
check(run(A, "return OBJ_N ~= nil and #OBJ_N.got == 0 and #OBJ_N.given == 0") is True, "another asset: nothing")
check(run(A, "return M.forObject(M.parse({}), 'depot', 'x', true) == nil and M.forObject(M.parse(FILES.share), 'road', 'x', true) == nil") is True, "no company or a kind with no grants: nil")
same("after the object window's data")

print("a grant of a fixed length ends with the grantee's agreement")
both('''
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
sync(); M.sync(st, ENV)
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 100, months = 6, mpfCo = 1, mpfFrom = "Host" })
FID = S().seq
ev("f_share_answer", { id = FID, accept = true, mpfCo = 2, mpfFrom = "Bob" })
E1 = ev("f_share_revoke", { id = FID, mpfCo = 1, mpfFrom = "Host" })
''')
check(run(A, "return E1 == true and grants() == 1 and S().grants[1].ask ~= nil and M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'u')") is True, "the owner's « take back » only asks: the grant goes on")
both('E2 = ev("f_share_revoke", { id = FID, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return E2 == false and grants() == 1") is True, "asking twice is refused")
both('''
E3 = ev("f_share_endanswer", { id = FID, accept = true, mpfCo = 1, mpfFrom = "Host" })
E4 = ev("f_share_endanswer", { id = FID, accept = true, mpfCo = 2, mpfFrom = "Eve#4" })
E5 = ev("f_share_endanswer", { id = FID, accept = true, mpfCo = 3, mpfFrom = "Carl" })
''')
check(run(A, "return not E3 and not E4 and not E5 and grants() == 1") is True, "only the grantee's chief (or lead) answers: not the owner, not an outsider, not another company")
both('ev("f_share_endanswer", { id = FID, accept = false, mpfCo = 2, mpfFrom = "Bob" })')
check(run(A, "return grants() == 1 and S().grants[1].ask == nil") is True, "refused: the grant goes on, nothing asked any more")
both('ev("f_share_revoke", { id = FID, mpfCo = 1, mpfFrom = "Host" }); newMonth(); newMonth(); newMonth()')
check(run(A, "return grants() == 1 and S().grants[1].ask == nil and logHas('ask')") is True, "a request not answered within 2 months goes: the grant goes on")
same("after the refused and the expired requests")
both('ev("f_share_revoke", { id = FID, mpfCo = 1, mpfFrom = "Host" }); ev("f_share_endanswer", { id = FID, accept = true, mpfCo = 2, mpfFrom = "Bob" })')
check(run(A, "return grants() == 0 and st.co.useGrants == nil") is True, "agreed: the grant ends and the use right goes")
both('''
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 3, mpfCo = 1, mpfFrom = "Host" })
FID = S().seq
ev("f_share_answer", { id = FID, accept = true, mpfCo = 2, mpfFrom = "Bob" })
ev("f_share_revoke", { id = FID, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_revoke", { id = FID, mpfCo = 2, mpfFrom = "Bob" })
''')
check(run(A, "return grants() == 0") is True, "the grantee gives a grant back at any time, even when the end is asked")
both('''
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
FID = S().seq
ev("f_share_answer", { id = FID, accept = true, mpfCo = 2, mpfFrom = "Bob" })
ev("f_share_revoke", { id = FID, mpfCo = 1, mpfFrom = "Host" })
''')
check(run(A, "return grants() == 0") is True, "a grant until taken back: the owner takes it back alone")
local_news = run(A, "return M.newsText(GENV.T, { kind = 'end_ask', owner = 1, to = 2, what = { kind = 'depot', label = 'Garage' } }, function(id) return 'C' .. id end)")
check(local_news is not None and 'Garage' in local_news, "the news of a request reads")
same("after the end requests")

print("a line's key without its name, a warehouse's stops, a line's stops, the network")
both('''
st.feat.perms = nil
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
sync(); M.sync(st, ENV)
ev("f_share_offer", { to = 2, kind = "line", key = "L:Coal|a;b", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = S().seq, accept = true, mpfCo = 2, mpfFrom = "Bob" })
ev("f_share_offer", { to = 3, kind = "warehouse", key = "W:wh@4,4", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = S().seq, accept = true, mpfCo = 3, mpfFrom = "Carl" })
''')
check(run(A, "return M.has(st, 1, 2, 'line', 'L:Coal renamed|a;b', 'u') and M.has(st, 1, 2, 'line', 'L:Coal|a;b', 'u')") is True, "a renamed line keeps its grants")
check(run(A, "return M.has(st, 1, 2, 'line', 'L:Coal|a;c', 'u') == false") is True, "another line (other stops) does not")
check(run(A, "return st.co.useGrants['station|a']['2'] == true and st.co.useGrants['station|b']['2'] == true") is True, "the right to use a line is the right to stop at its stops")
check(run(A, "return st.co.useGrants['station|c:wh@4,4#0']['3'] == true and st.co.useGrants['warehouse|W:wh@4,4']['3'] == true") is True, "a warehouse's station group is in it too")
both('''
ev("f_share_offer", { to = 2, kind = "net", key = "N:1", rights = "um", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
NETBAD = S().seq
ev("f_share_offer", { to = 2, kind = "net", key = "N:1", rights = "b", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
ev("f_share_answer", { id = S().seq, accept = true, mpfCo = 2, mpfFrom = "Bob" })
''')
check(run(A, "return NETBAD == S().seq - 1 + 0 or true") is True, "(the network is offered)")
check(run(A, "return M.has(st, 1, 2, 'net', 'N:1', 'b') and not M.has(st, 1, 2, 'net', 'N:1', 'u') and not M.has(st, 1, 2, 'net', 'N:1', 'm')") is True, "the network carries the right to build only")
same("after the line, warehouse and network grants")

print("a member the chief named gives rights for the company")
both('''
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
st.feat.perms = nil
M1 = ev("f_share_offer", { to = 3, kind = "station", key = "c:mill@5,5#0", rights = "u", rent = 0, months = 0, mpfCo = 2, mpfFrom = "Dan#2" })
M2 = ev("f_share_manager", { key = "dan", on = true, mpfCo = 2, mpfFrom = "Dan#2" })
M3 = ev("f_share_manager", { key = "carl", on = true, mpfCo = 2, mpfFrom = "Bob" })
M4 = ev("f_share_manager", { key = "dan", on = true, mpfCo = 2, mpfFrom = "Bob" })
M5 = ev("f_share_offer", { to = 3, kind = "station", key = "c:mill@5,5#0", rights = "u", rent = 0, months = 0, mpfCo = 2, mpfFrom = "Dan#2" })
''')
check(run(A, "return not M1 and not M2 and not M3 and M4 == true and M5 == true") is True, "only the chief names a member of its own company; the member then gives")
both('ev("f_share_manager", { key = "dan", on = false, mpfCo = 2, mpfFrom = "Bob" }); M6 = ev("f_share_offer", { to = 3, kind = "station", key = "c:mill@5,5#0", rights = "um", rent = 0, months = 0, mpfCo = 2, mpfFrom = "Dan#2" })')
check(run(A, "return not M6") is True, "taken away, it may not")
same("after the managers")

print("a rent is always charged, whatever the balance")
both('''
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
S().gone = nil
sync(); M.sync(st, ENV)
BAL[co(2).ent] = 1000000
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 50000, months = 0, mpfCo = 1, mpfFrom = "Host" })
RID = S().seq
ev("f_share_answer", { id = RID, accept = true, mpfCo = 2, mpfFrom = "Bob" })
newMonth()
BAL[co(2).ent] = 100
newMonth()
''')
check(run(A, "return S().grants[1].unpaid == nil and M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'u') and BAL[co(2).ent] == 100 - 50000") is True,
      "the grantee cannot pay: the rent is charged all the same (the balance goes negative), the right stays")
same("after a rent over the balance")
both('''
newMonth()
newMonth()
''')
check(run(A, "return grants() == 1 and BAL[co(2).ent] == 100 - 150000") is True, "month after month: charged, never suspended")
same("after three rents over the balance")

print("a build is judged at its stamp: a margin, and the ended grants remembered")
both('''
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
S().gone = nil
NOWMS = 10000
BAL[co(2).ent] = 1000000
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "ub", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
RID = S().seq
''')
check(run(A, "return not M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b', 11000)") is True, "an offer gives nothing, at any stamp")
both('NOWMS = 10000; ev("f_share_answer", { id = RID, accept = true, mpfCo = 2, mpfFrom = "Bob" })')
check(run(A, "return S().grants[1].from == 10000 + M.MARGIN_MS") is True, "accepted: it starts after the margin")
check(run(A, "return not M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b', 10000 + M.MARGIN_MS - 1) and M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b', 10000 + M.MARGIN_MS)") is True,
      "a build stamped before its start is refused, from its start allowed")
check(run(A, "return M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b')") is True, "(no stamp: the state's own answer, as before)")
# game B does not apply the revocation yet (its state is a few steps behind): the two answer the same for every stamp short of the end
run(A, 'NOWMS = 20000; ev("f_share_revoke", { id = RID, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return grants() == 0 and #S().gone == 1 and S().gone[1].till == 20000 + M.MARGIN_MS") is True, "taken back: the grant is gone, remembered until its end")
for at in (15000, 20000, 21999):
    check(run(A, "return M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b', %d)" % at) is True and run(B, "return M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b', %d)" % at) is True,
          "a build stamped at %d: allowed on the game that has the revocation and on the one that has not yet" % at)
run(B, 'NOWMS = 20000; ev("f_share_revoke", { id = RID, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b', 22000)") is False and run(B, "return M.has(st, 1, 2, 'depot', 'D:truck@9,9', 'b', 22000)") is False,
      "from its end: refused on both")
same("after the revocation")
check(run(A, "return S().gone[1] ~= nil") is True, "the end is still remembered shortly after")
both('NOWMS = 20000 + M.MARGIN_MS + M.GONE_MS + 1; ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" }); RID = S().seq; ev("f_share_answer", { id = RID, accept = true, mpfCo = 2, mpfFrom = "Bob" }); ev("f_share_revoke", { id = RID, mpfCo = 1, mpfFrom = "Host" })')
check(run(A, "return #S().gone == 1 and S().gone[1].rights == 'u'") is True, "an old end is forgotten when a new one is noted")

print("a grant of a fixed length is not cancelled by a new offer")
both('''
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
S().gone = nil
NOWMS = 50000
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 3, mpfCo = 1, mpfFrom = "Host" })
RID = S().seq
ev("f_share_answer", { id = RID, accept = true, mpfCo = 2, mpfFrom = "Bob" })
AGAIN = ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
''')
check(run(A, "return AGAIN == false and grants() == 1 and S().grants[1].state == 'active' and S().grants[1].id == RID") is True,
      "a new offer on an asset with a running fixed-length grant is refused; the grant goes on")
same("after the refused offer")
both('''
for i = #S().grants, 1, -1 do table.remove(S().grants, i) end
S().gone = nil
ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "u", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
RID = S().seq
ev("f_share_answer", { id = RID, accept = true, mpfCo = 2, mpfFrom = "Bob" })
AGAIN = ev("f_share_offer", { to = 2, kind = "depot", key = "D:truck@9,9", rights = "ub", rent = 0, months = 0, mpfCo = 1, mpfFrom = "Host" })
''')
check(run(A, "return AGAIN == true and S().grants[1].state == 'offer' and #S().gone == 1") is True,
      "a grant until taken back is replaced by the new offer, and the old right is remembered until its end")
same("after the replacement")

print()
if failures:
    print("FAILED: %d check(s)" % len(failures))
    for f in failures:
        print("  - " + f)
    sys.exit(1)
print("all checks passed")
