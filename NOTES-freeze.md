# conedit by both games: one game closed (2026-12-23, 0.9.12 and 0.9.13)

## Cause: the scenario itself, not a handshake and not a product path
- Not a wait: on the stopped game every log stops in the same 50 ms (mod.log, "gui alive", out.log, native_steps.txt). The game
  wrote a crash dump each time (crash_dump/73707897-..._103208.dmp at 14:06, 749ddf52-..._105215.dmp at 16:03); the process then
  stayed up in its crash handler ("Thread did not respond to ping"), so the launcher saw "no clock for 120 s", not a crash.
- Both dumps: access violation (0xc0000005) in VCRUNTIME140 memcpy, source pointer garbage (0x5bf180, 0x81d0000076d), called from
  0x543a060 (string copy) <- 0x197c300 <- 0x2ad9490 <- the Lua VM. 0x2ad9490 is registered in 0x2a39ec0 as the getter of
  "fileName" of the type that has transf / params / fileName: a construction's component.
- H.conedit (and H.conbulldoze) kept `pc`, the engine's own Construction component of the construction they rebuild, and read
  `pc.fileName` 20 frames AFTER the build that removed it: freed memory. The surviving game shows the same read: its result line
  is "conedit : built" with an EMPTY name. The game that crashed is the one whose line never came (host on 0.9.13, client on 0.9.12).
- The scenario's old comment ("a scripted rebuild of one crashes the builder's game") described the same defect.

## Change
- mpfever_autotest.lua: both scenarios copy the name to a Lua string before the build (pcName). tests/test_conname0913.py.
- No switch: test code only, nothing a player runs.

## Not verified
- In game: rerun `conedit,conbulldoze,conparams,gscon` with MPFEVER_TOGETHER=1; the result line must carry the file name.
- What remains of that run once the crash is gone: both games edit the same terminal at one step; each refuses the other's copy
  ("Construction impossible", "two steps: street part BUILT ... construction refused (desync)") and a resynchronisation is asked.
  That is the known same-step collision on one construction, by design a reload; whether the half-applied "street part" is undone
  before the reload was not looked at.
- Other late reads of a kept component in the scenarios (lines ~3930-4075, station edit rounds) were not checked one by one.
- Product code keeping a component userdata across a build was not audited (see memory: engine result GC lifetime).

## CHANGELOG entry (section 0.9.13)
  - TESTS: the scenarios conedit and conbulldoze read their construction's name before the build (they read the engine's freed
    component after it: an empty name, or the game closed when both games edited the same station at once).

## REGRESSIONS row
| The **autotest scenarios never read an engine component after the build that removes its construction** (conedit, conbulldoze: the name is copied to a Lua string first) | 0.9.13 | H.conedit, H.conbulldoze | test_conname0913.py |
