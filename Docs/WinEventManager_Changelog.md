# WinEventManager - changelog

Every line below is a change that was executed and printed by a probe, not a intention.
The probes live with the harness that replays them (28 gate entries, x86 and x64).

## 1.4.1 - 2026-11-17

- **Fixed the ownership read of `_WinEvent_RegisterSource`.** `__WinEvent_RegQueryValueEx`
  read the type and the size of a registry value with `DllStructGetData` on the buffer that
  `RegQueryValueExW` fills through `*`-parameters. In AutoIt those out-parameters come back
  in the `DllCall` result array, never in the struct, so the read always returned an empty
  string: a source this UDF had registered was reported as belonging to another application
  the second time it was registered (`@error = 6`). The helper now takes type and size from
  `$aRet[4]` / `$aRet[6]`, passes the buffer as `ptr`, and checks `@error`, `IsArray` and
  `$aRet[0]` separately. Public signature unchanged.
- This branch was unreachable without elevation; it is now covered by `probe14` (17
  assertions, tests the helper directly) and by `probe13` run as administrator
  (`RESULT ok=9 fail=0`).

## 1.4.0 - 2026-11-17

- **Stable handler IDs.** `_WinEvent_RegisterHandler` returns an ID that never moves while
  the handler lives and is never reissued; `_WinEvent_UnregisterHandlerById($iId)` is new.
  IDs used to be row positions, so removing a handler shifted every later ID.
- **Wildcard subscriptions.** A registration name may contain `*` (any run) and `?` (one
  character), compiled once at registration and matched case-insensitively at delivery, for
  both `_WinEvent_Trigger` and the queue.
- **One-shot handlers.** `$bOnce` as the fifth parameter of `_WinEvent_RegisterHandler`. The
  handler is removed after its run, including when the call could not be made, so a broken
  one-shot cannot stay armed.
- **Refusal by returning `False`.** A handler that returns the literal Boolean `False`
  declines the event; it is not counted among the handlers that ran. Only `False` counts:
  the test is `VarGetType($vRet) = "Bool" And Not $vRet`, because in AutoIt `False = ""` is
  true and a handler that returns nothing gives `Int32 0`.
- **Retry budget.** `_WinEvent_RetryLimit($n)` grants `n` extra delivery attempts inside the
  same call (default `0`, the behaviour of every earlier version).
- **Dead-letter store.** An event nobody took is parked with its stamp, name, payload,
  reason and attempt count: `_WinEvent_DeadLettered`, `_WinEvent_DeadLetter($iIndex)`,
  `_WinEvent_Redeadmit`, `_WinEvent_ClearDeadLetters`, `_WinEvent_DeadMax`. Payloads keep
  their type, an array stays an array. `_WinEvent_SaveToFile` gained flag `4` for them.
- Handler and dead-letter tables carry their width in one constant each
  (`$WINEVENT_H_COLS`, `$WINEVENT_D_COLS`); a guard in the gate fails the build if any
  `ReDim` reintroduces a literal column count.

## 1.3.2 - 2026-11-17

- **Fixed a collision with the standard library.** The UDF declared the six
  `Global Const $EVENTLOG_*` that `<EventLog.au3>` also declares. Two `Global Const` with
  the same name kill a script at load time ("Can not redeclare a constant."), and
  `<EventLog.au3>` is exactly what you use to read back what this UDF writes, so the
  collision was certain to be met. Renamed to `$WINEVENT_TYPE_SUCCESS|ERROR|WARNING|
  INFORMATION|AUDIT_SUCCESS|AUDIT_FAILURE` (same `winbase.h` values), no back-compat alias,
  and `_WinEvent_Write` documents that the `$EVENTLOG_*` constants can be passed as-is.
- `probe10` proves the coexistence: write with the UDF, read with `_EventLog__Read` in the
  same process (`scanned=25 mine=2`).
- Every name declared by the UDF was then checked against 16,613 names declared in
  `C:\Program Files (x86)\AutoIt3\Include`: 6 collisions before, 0 after.

## 1.3.1 - 2026-11-17

- **Real timestamps.** The queue was stamped with `TimerInit()` ticks
  (`124610017044|E|hello` in an export); rows now carry `YYYY-MM-DD HH:MM:SS.mmm`, built
  from a prefix recomputed only when `@SEC` changes.
- **A journal, separate from the queue.** `SaveToFile` used to export only what was still
  queued, so everything already delivered was lost. Every `POSTED` and `DISPATCHED` event
  is now journaled (ring, 5000 rows by default, oldest evicted and counted in `@extended`
  of `_WinEvent_Journal`). New: `_WinEvent_Journal`, `_WinEvent_ClearJournal`.
- **Journal rows are frozen.** Assigning an array into an array cell keeps a reference in
  AutoIt, so a handler mutating `ByRef $vData` would have rewritten history; the value is
  copied out at push time (`journal_leaked_mutation=False`).
- **Clean export.** `\`, `|`, CR and LF are escaped, and a typed cell is rendered
  (`[a, b]`, `[rows=2, cols=2]`, `[object]`, `True`) instead of an empty field.
  `_WinEvent_SaveToFile($sFile, $sMode, $iWhat)` returns the row count in `@extended`.
- **Registry safety.** Source and log names are validated against
  `[A-Za-z0-9 ._-]{1,255}` (`@error = 11`), names Windows owns are refused
  (`@error = 12`), and a source is only deleted if this process registered it
  (`@error = 13`). All three guards run before the administrator check, so they are
  testable unelevated. Registering over a source whose `EventMessageFile` is somebody
  else's is refused with `@error = 6` instead of overwriting it. The active source is now
  remembered, so `_WinEvent_Write` finally signs the name you registered.

## 1.2.0 - 2026-11-16

- **`@error` repaired end to end.** The root defect: `Return OtherFunc()` hands back the
  value but resets `@error`, so all 42 `Return __WinEvent_SetError(...)` sites made the
  documented contract "Failure - False and sets @error" false - five different failures
  (unprivileged `RegisterSource`, empty `Write`, `Trigger` with no handler, unmatched
  `UnregisterHandler`, `Write` after `Shutdown`) all came back `rv=0 err=0`. The idiom is
  now `Return SetError(__WinEvent_SetError($code, $msg, $api), 0, False)`, which carries the
  code as a value, and the registry helpers report failure through their return value.
- **No more fatal error when a handler unregisters itself** (the classic one-shot pattern):
  `Array variable has incorrect number of subscripts` at the dispatch loop. Delivery now
  walks a snapshot of the matching registrations, resized outside the loop.
- **Priorities are honoured.** `$iPriority` was written and never read, so delivery order
  was registration order; it is now a stable sort, highest first.
- **Handlers declare their arity** (`$iParams` = 0, 1 or 2). A 0-, 1- or 3-parameter
  handler used to fail inside `Call()` and the UDF swallowed the evidence: four handlers
  were reported as "invoked=4" while the function was called 0 times. An uncallable handler
  is now reported as `@error = 10` with its name in the message.
- **Queue and journal are ring buffers.** The queue used to `ReDim` on every push and
  compact on every pop: 1000 pushes took 904.9 ms and 1000 drains 3312.7 ms. Now 1000 push
  and 1000 drain run in tens of milliseconds and the cost per event stays flat at 2000.
  New: `_WinEvent_Queued()`.
- `Process(2.5)` and `EnableAdlib(200.5)` are truncated with `Int()` instead of being
  thrown away; `SaveToFile` reads the ring correctly.

## 1.1.0 - baseline before the audit

- 715 lines, 16 public functions, no priorities, no IDs, no masks, no one-shot, no journal,
  no dead letters. Everything from 1.2.0 onward comes from that audit.
