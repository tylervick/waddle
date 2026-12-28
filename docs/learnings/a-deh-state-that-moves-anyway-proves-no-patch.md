# `dehtab`, `cheats` and `pars` move in every Freedoom session, so "it changed" does not show a patch applied

Measured on 2026-12-22 writing `PatchTextLengthTests` for issue #741 (a
DeHackEd `Text` line with a negative length).

The first version of that test checked that the `Misc` section after the bad
line had applied by comparing `dehtab` in `WoofIOS_DebugDehNow` (after the
session) with `dehtab` in `WoofIOS_DebugSessionEntryState` (before
`D_DoomMain`), the way `SessionStartStateTests.testModdedSessionDoesNotLeakIntoTheNext`
does. With the fix reverted, the parser swallowed the `Misc` header and the
section never applied, and the test still passed: the two hashes differed
anyway. The label from that run, with no `Cheat`, `[PARS]` or applied `Misc`
in the test's patch:

```
now dehtab=c6f4ed2f dehfiles=1 cheats=2 pars=27 dehwarn=1 inithealth=100
```

- `cheats` and `pars` are not zero because Freedoom's own `DEHACKED` lump has
  `Cheat` and `[PARS]` sections (and `Frame` and `[STRINGS]`), and it loads in
  every Freedoom session.
- `dehtab` hashes the weapon, ammo and misc tables. Freedoom's lump has none of
  those sections, and the hash still moved between session entry and session
  end. Why was not tracked down.

So a "now differs from entry" assertion on any of the three passes whether or
not the test's own patch did anything. To show a patch applied, read back a
value the patch sets: `inithealth=` in `WoofIOS_DebugDehNow` is `Initial
Health`, 100 unless a `Misc` section changed it, and `PatchTextLengthTests`
compares it with the 150 its patch asks for. That version fails with the fix
reverted (`inithealth=100`).

Not changed here: `testModdedSessionDoesNotLeakIntoTheNext` still has the
three "the patch really applied" assertions of this kind (`dehtab`, `cheats`,
`pars`). Its subject, that the *next* session starts fresh, is compared field
by field against a fresh entry and does not rest on them.

**Provenance:** 2026-12-22, issue #741.
