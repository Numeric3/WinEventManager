# WinEventManager 1.4.1 - guide

Author: Numeric1. Requires AutoIt 3.3.14.0 or higher, Windows, no external DLL to ship.
Runs as verified on both the x86 and the x64 interpreter (see "How this package was
verified" at the end).

## Contents

1. [What it is, and what it is not](#1-what-it-is-and-what-it-is-not)
2. [Install](#2-install)
3. [First script](#3-first-script)
4. [Handler model](#4-handler-model)
5. [Synchronous, queued, background](#5-synchronous-queued-background)
6. [Refusal, retry budget, dead letters](#6-refusal-retry-budget-dead-letters)
7. [Journal and export](#7-journal-and-export)
8. [The Windows Event Log half](#8-the-windows-event-log-half)
9. [Reading errors](#9-reading-errors)
10. [Behaviour inside a handler](#10-behaviour-inside-a-handler)
11. [Limits, named](#11-limits-named)
12. [How this package was verified](#12-how-this-package-was-verified)

---

## 1. What it is, and what it is not

WinEventManager is two halves that share one lifecycle:

| Half | Functions | What it gives you |
|---|---|---|
| Windows Event Log writer | `_WinEvent_Write`, `_WinEvent_RegisterSource`, `_WinEvent_UnregisterSource` | Entries in the system event log through `advapi32.dll`, with an optional registered source |
| In-process event bus | `_WinEvent_RegisterHandler`, `_WinEvent_Trigger`, `_WinEvent_Post`, `_WinEvent_Process`, plus the reliability and history functions | Prioritised, wildcard, one-shot callbacks, a queue, a retry budget, a dead-letter store and an exportable journal |

It is **not** a listener: it does not watch the OS for events, it does not read the event
log, and it does not cross process boundaries. To read back what it wrote, use the
standard `<EventLog.au3>` in the same script - the two coexist (the UDF deliberately uses
`$WINEVENT_TYPE_*` names so nothing collides with the `$EVENTLOG_*` constants).

## 2. Install

Copy `Include\WinEventManager.au3` into your AutoIt `Include` directory, or next to your
script, then:

```autoit
#include <WinEventManager.au3>       ; from the Include directory
#include ".\WinEventManager.au3"     ; or from the script folder
```

The file is `#include-once`, so including it from several of your own files is harmless.
No `#AutoIt3Wrapper` directive, no additional UDF and no DLL file are needed.

`Examples\WinEventManager_Example.au3` is the tour. It includes `../Include/WinEventManager.au3`,
so it runs straight out of the extracted folder - nothing to install, nothing to configure.
Run it from a console to see the output:

```
AutoIt3.exe /ErrorStdOut WinEventManager_Example.au3
```

It prints one numbered section per subsystem - startup, handlers and priority, one-shot,
wildcards, handler IDs, the queue, refusal / retry / dead letters / re-admission, the
journal and its export, a named error, background pumping, and one Windows Event Log
entry - writes `WinEventManager_Example.log` next to itself, and finishes with
`RESULT ok`. The only path it describes instead of running is `_WinEvent_RegisterSource`,
which writes under `HKLM`.

## 3. First script

```autoit
#include <WinEventManager.au3>

_WinEvent_Startup()
_WinEvent_RegisterHandler("Job.Done", _OnJobDone)
_WinEvent_Trigger("Job.Done", "report.pdf")
_WinEvent_Shutdown()

Func _OnJobDone($sEvent, $vData)
    ConsoleWrite($sEvent & " -> " & $vData & @CRLF)
EndFunc
```

Output:

```
Job.Done -> report.pdf
```

## 4. Handler model

A handler is a plain AutoIt function. Declare with `$iParams` how many parameters it
takes:

| `$iParams` | Signature | Use |
|---|---|---|
| 0 | `Func H()` | "something happened" |
| 1 | `Func H($sEvent)` | needs the name only |
| 2 | `Func H($sEvent, $vData)` | default, the payload too |

Registration returns a **stable ID**: it never changes while the handler lives and is
never reissued to another handler, so a handler can always be removed precisely with
`_WinEvent_UnregisterHandlerById($iId)` - the only way to drop a masked registration.

Ordering is by priority (higher first), and registration order breaks ties. Names may
carry `*` (any run of characters) and `?` (one character), compared case-insensitively.
`$bOnce = True` arms a handler for a single delivery, and the UDF removes it even if the
call itself failed, so a broken one-shot cannot stay armed.

```autoit
#include <WinEventManager.au3>

_WinEvent_Startup()
Local $iWide = _WinEvent_RegisterHandler("Audit.*", _Wide, 10)
_WinEvent_RegisterHandler("Audit.Logon", _Logon, 5)
_WinEvent_RegisterHandler("Audit.Logon", _Once, 1, 2, True)

ConsoleWrite("first  ran=" & _WinEvent_Trigger("Audit.Logon") & @CRLF)
ConsoleWrite("second ran=" & _WinEvent_Trigger("Audit.Logon") & @CRLF)
ConsoleWrite("other  ran=" & _WinEvent_Trigger("Audit.Logoff") & @CRLF)

_WinEvent_UnregisterHandlerById($iWide)
ConsoleWrite("after unregister ran=" & _WinEvent_Trigger("Audit.Logon") & @CRLF)
_WinEvent_Shutdown()

Func _Wide($sEvent, $vData)
    ConsoleWrite("  wide:  " & $sEvent & @CRLF)
EndFunc

Func _Logon($sEvent, $vData)
    ConsoleWrite("  logon: " & $sEvent & @CRLF)
EndFunc

Func _Once($sEvent, $vData)
    ConsoleWrite("  once:  " & $sEvent & @CRLF)
EndFunc
```

Output:

```
  wide:  Audit.Logon
  logon: Audit.Logon
  once:  Audit.Logon
first  ran=3
  wide:  Audit.Logon
  logon: Audit.Logon
second ran=2
  wide:  Audit.Logoff
other  ran=1
  logon: Audit.Logon
after unregister ran=1
```

Reading it: the mask fired, the two `Audit.Logon` handlers ran behind the higher-priority
wildcard, the one-shot disappeared after the first delivery, and removing the ID took the
masked handler with it.

Registering the same callback twice under the same name is refused with `@error = 6`.
Registering a name that does not exist is **not** refused at registration time (AutoIt
cannot probe a function without calling it); you meet it at delivery, as `@error = 10`.

## 5. Synchronous, queued, background

`_WinEvent_Trigger` delivers before it returns. `_WinEvent_Post` only queues, and
`_WinEvent_Process` delivers later - which is what you want from a place where a callback
must not run (inside another callback, inside a critical section, or before a window
exists).

```autoit
#include <WinEventManager.au3>

_WinEvent_Startup()
_WinEvent_RegisterHandler("Tick", _Tick)
Local $i
For $i = 1 To 3
    _WinEvent_Post("Tick", $i)
Next
ConsoleWrite("queued=" & _WinEvent_Queued() & @CRLF)
ConsoleWrite("processed=" & _WinEvent_Process() & @CRLF)
ConsoleWrite("queued=" & _WinEvent_Queued() & @CRLF)
_WinEvent_Shutdown()

Func _Tick($sEvent, $vData)
    ConsoleWrite("  tick " & $vData & @CRLF)
EndFunc
```

```
queued=3
  tick 1
  tick 2
  tick 3
processed=3
queued=0
```

The queue is a ring buffer of `$__g_WinEvent_iQueueMax` events (1000 by default);
`_WinEvent_Post` returns `False` with `@error = 9` when it is full rather than dropping
silently. Delivery is FIFO, and masked registrations are matched at pumping time.

`_WinEvent_Process($iMax)` caps the work per call, which is how you keep a UI responsive:

```autoit
While 1
    Switch GUIGetMsg()
        Case $GUI_EVENT_CLOSE
            Exit
    EndSwitch
    _WinEvent_Process(20)
WEnd
```

If you would rather not write the pump at all:

```autoit
#include <WinEventManager.au3>

_WinEvent_Startup()
_WinEvent_RegisterHandler("Tick", _Tick)
_WinEvent_EnableAdlib(50)
_WinEvent_Post("Tick", "from the queue")
Local $h = TimerInit()
While _WinEvent_Queued() And TimerDiff($h) < 2000
    Sleep(20)
WEnd
_WinEvent_DisableAdlib()
ConsoleWrite("drained without an explicit _WinEvent_Process, queued=" & _WinEvent_Queued() & @CRLF)
_WinEvent_Shutdown()

Func _Tick($sEvent, $vData)
    ConsoleWrite("  tick " & $vData & @CRLF)
EndFunc
```

```
  tick from the queue
drained without an explicit _WinEvent_Process, queued=0
```

The `Sleep()` in that loop stands for anywhere AutoIt yields control. An Adlib callback
does not run while your script is computing, only between instructions that block, so a
busy loop still needs an explicit `_WinEvent_Process`.

Closing a script cleanly:

```autoit
_WinEvent_Startup()
OnAutoItExitRegister("_Cleanup")
; ...
Func _Cleanup()
    _WinEvent_Shutdown()
EndFunc
```

`_WinEvent_Shutdown` is idempotent, so calling it both explicitly and from the exit hook
is safe.

## 6. Refusal, retry budget, dead letters

A handler that decides it is not the right taker returns the literal `False`. Only the
Boolean `False` means that: returning nothing gives `Int32 0`, which would compare equal
to `False` but is treated as acceptance.

Refused (or uncallable) deliveries do not vanish. `_WinEvent_RetryLimit($n)` grants `$n`
extra attempts inside the same call, and an event nobody took after those attempts goes to
the dead-letter store with its payload intact.

```autoit
#include <WinEventManager.au3>

_WinEvent_Startup()
_WinEvent_RetryLimit(2)
_WinEvent_RegisterHandler("Order", _Closed)

Local $iRan = _WinEvent_Trigger("Order", "A-100")
ConsoleWrite("ran=" & $iRan & " dead=" & _WinEvent_DeadLettered() & @CRLF)

Local $aDead = _WinEvent_DeadLetter(1)
If IsArray($aDead) Then
    ConsoleWrite("dead[" & $aDead[1] & "] payload=" & $aDead[2] & " reason=" & $aDead[3] & " attempts=" & $aDead[4] & @CRLF)
EndIf

Local $aPayload[2] = ["A-101", 7]
_WinEvent_Post("Order", $aPayload)
_WinEvent_Process()

Local $aSecond = _WinEvent_DeadLetter(2)
If IsArray($aSecond) Then
    Local $p = $aSecond[2]
    ConsoleWrite("dead[" & $aSecond[1] & "] payload[0]=" & $p[0] & " payload[1]=" & $p[1] & @CRLF)
EndIf
_WinEvent_Shutdown()

Func _Closed($sEvent, $vData)
    Return False ; the warehouse is shut, refuse the delivery
EndFunc
```

```
ran=0 dead=1
dead[Order] payload=A-100 reason=refused=1 attempts=3
dead[Order] payload[0]=A-101 payload[1]=7
```

Note the two rules the example carries: `_WinEvent_DeadLetter` is 1-based and oldest
first, and an array payload must be copied out before it is indexed (`$p = $aDead[2]`,
then `$p[0]`) because AutoIt reads `$aDead[2][0]` as a two-dimensional subscript and stops
with "subscript dimension range exceeded".

When the condition that caused the refusals is gone, `_WinEvent_Redeadmit` puts the
letters back at the tail of the queue with their counters reset:

```autoit
#include <WinEventManager.au3>

Global $g_bOpen = False

_WinEvent_Startup()
_WinEvent_RegisterHandler("Order", _Warehouse)

ConsoleWrite("closed: ran=" & _WinEvent_Trigger("Order", "A-100") & " dead=" & _WinEvent_DeadLettered() & @CRLF)

$g_bOpen = True
ConsoleWrite("re-admit=" & _WinEvent_Redeadmit() & @CRLF)
ConsoleWrite("open:   processed=" & _WinEvent_Process() & " dead=" & _WinEvent_DeadLettered() & @CRLF)
_WinEvent_Shutdown()

Func _Warehouse($sEvent, $vData)
    If Not $g_bOpen Then Return False
    ConsoleWrite("  picked " & $vData & @CRLF)
    Return True
EndFunc
```

```
closed: ran=0 dead=1
re-admit=1
  picked A-100
open:   processed=1 dead=0
```

## 7. Journal and export

The queue forgets an event as soon as it is delivered. The journal does not: every event
that reached a handler is recorded (`POSTED` when it entered the queue, `DISPATCHED` when
it was delivered), oldest dropped first when the configured maximum is reached, and the
drop count is reported, never hidden.

```autoit
#include <WinEventManager.au3>

_WinEvent_Startup()
_WinEvent_RegisterHandler("Sync", _Sync)
_WinEvent_Trigger("Sync", "row=42")
_WinEvent_Post("Sync", "queued row")
_WinEvent_Process()

ConsoleWrite("journal=" & _WinEvent_Journal() & " queued=" & _WinEvent_Queued() & @CRLF)

Local $sFile = @TempDir & "\WinEventManager_journal.txt"
Local $bOk = _WinEvent_SaveToFile($sFile, "w", 7)
Local $iRows = @extended
ConsoleWrite("saved=" & $bOk & " rows=" & $iRows & " file=" & $sFile & @CRLF)
_WinEvent_Shutdown()

Func _Sync($sEvent, $vData)
    ConsoleWrite("  sync " & $vData & @CRLF)
EndFunc
```

```
  sync row=42
  sync queued row
journal=3 queued=0
saved=True rows=3 file=C:\Users\...\WinEventManager_journal.txt
```

`journal=3` because the delivery of the queued event writes a second `DISPATCHED` row next
to its `POSTED` row. The file that run produced:

```
=== WinEventManager export 2026-11-18 16:10:25.430 ===
[pending] 0 event(s) not dispatched yet, oldest first
[journal] 3 record(s), oldest first
2026-11-18 16:10:25.430|DISPATCHED|Sync|row=42|invoked=1 failed=0
2026-11-18 16:10:25.430|POSTED|Sync|queued row|queued=1
2026-11-18 16:10:25.430|DISPATCHED|Sync|queued row|invoked=1 failed=0
[deadletter] 0 event(s) no handler took, oldest first
```

Format: `timestamp|state|event|data|detail`, one line per record. Structural lines start
with `[` or `===` and never with a timestamp, so a parser can skip them without guessing.
Backslash, pipe and line breaks inside a field come out escaped as `\\`, `\|`, `\r`, `\n`,
and an array payload is rendered as `[a, b]` instead of nothing. `$iWhat` selects what to
write: `1` pending queue, `2` journal, `4` dead letters (`3` and `7` are the combinations).

A journal row holds the value the payload had **when it was journaled**: the UDF breaks the
array reference at push time, so a handler that changes `$vData` cannot rewrite history.

## 8. The Windows Event Log half

Writing needs no privileges:

```autoit
#include <WinEventManager.au3>

_WinEvent_Startup()
Local $bOk = _WinEvent_Write("Backup finished in 42 s.")
Local $iErr = @error
ConsoleWrite("write=" & $bOk & " err=" & $iErr & @CRLF)

Local $bWarn = _WinEvent_Write("Disk low on space.", "", $WINEVENT_TYPE_WARNING, 0, 1002)
Local $iWarn = @error
ConsoleWrite("warning=" & $bWarn & " err=" & $iWarn & @CRLF)
_WinEvent_Shutdown()
```

```
write=True err=0
warning=True err=0
```

The empty `$sSource` means "the source this UDF last registered", and `AutoItScript` when
`_WinEvent_RegisterSource` was never called.

Registering a source writes under `HKLM` and is the one part of the UDF that needs an
elevated process. The guards run in this order, which is what makes them testable without
elevation:

| Check | Refusal |
|---|---|
| charset: letters, digits, space, dot, underscore, hyphen, 1 to 255 characters | `@error = 11` |
| reserved name (`EventLog`, `Application Error`, `Service Control Manager`, `Microsoft-Windows-...`, ...) | `@error = 12` |
| privileges | `@error = 8` |
| the name exists and its `EventMessageFile` is not this UDF's | `@error = 6`, registry left untouched |

```autoit
_WinEvent_Startup()

Local $bCharset = _WinEvent_RegisterSource("Bad*Name")
Local $iErr = @error
ConsoleWrite("bad name: rv=" & $bCharset & " err=" & $iErr & " msg=" & _WinEvent_GetLastErrorMsg() & @CRLF)

Local $bReserved = _WinEvent_RegisterSource("EventLog")
Local $iReserved = @error
ConsoleWrite("reserved name: rv=" & $bReserved & " err=" & $iReserved & @CRLF)

Local $bSource = _WinEvent_RegisterSource("MyApp")
Local $iSource = @error
ConsoleWrite("own name: rv=" & $bSource & " err=" & $iSource & " admin=" & IsAdmin() & @CRLF)
```

Unelevated, that prints:

```
bad name: rv=False err=11 msg=Source name 'Bad*Name' uses a character outside letters, digits, space, dot, underscore, hyphen
reserved name: rv=False err=12
own name: rv=False err=8 admin=0
```

`_WinEvent_UnregisterSource` refuses anything this process did not register (`@error = 13`)
and anything Windows owns (`@error = 12`): an earlier build could reach `Application Error`
or `Microsoft-Windows-...` by deleting an arbitrary sub-key of the EventLog tree, and that
path is closed. Ownership is deliberately per process - a source created by an installer in
a previous run is not claimed unless it carries this UDF's `EventMessageFile`
(`%SystemRoot%\System32\eventlog.dll`).

## 9. Reading errors

Every public function follows one contract: a failure returns `False` (or `0` where a
count is documented) **and** sets `@error` to a `$WINEVENT_ERR_*` code; `@extended` carries
the detail (a count, an LSTATUS, a drop counter). The full table is in
`WinEventManager_API.md`.

Because `@error` is overwritten by the next function call, capture it the way the listings
above do:

```autoit
Local $bOk = _WinEvent_RegisterSource("MyApp")
Local $iErr = @error
If Not $bOk Then
    ConsoleWrite("source refused, err=" & $iErr & " : " & _WinEvent_GetLastErrorMsg() & @CRLF)
EndIf
```

Two functions never fail and always return a value: `_WinEvent_IsInitialized` and
`_WinEvent_GetLastError` / `_WinEvent_GetLastErrorMsg`. The recorded error is cleared only
by `_WinEvent_Startup` and `_WinEvent_Shutdown`, on purpose: a success right after a
failure must not hide what went wrong. If you need "did the last call fail", read `@error`
from that call, not `_WinEvent_GetLastError()`.

Calling anything before `_WinEvent_Startup` is the one error worth seeing once, because it
is the one you will actually hit while editing:

```autoit
Local $bEarly = _WinEvent_Trigger("Job.Done")
Local $iEarly = @error
ConsoleWrite("before Startup: rv=" & $bEarly & " err=" & $iEarly & " msg=" & _WinEvent_GetLastErrorMsg() & @CRLF)
```

```
before Startup: rv=False err=2 msg=WinEventManager not initialized
```

## 10. Behaviour inside a handler

Measured, and covered by the gate:

- **A handler may unregister itself or another handler during delivery.** The walk runs on
  a snapshot of the matching registrations, so every handler that was live when the event
  started still runs, and the table ends in the state the handlers left it (the gate case
  prints `triggered=3 live=0`). This is what makes a hand-rolled one-shot pattern safe.
- **A handler may post events.** Posting does not deepen the dispatch stack: the gate case
  moves 6 events and reports `max_handler_stack=1`, because posted events wait for the
  pump instead of being delivered inside the current walk.
- **A handler that calls `_WinEvent_Shutdown()` is on its own.** Finish the work first.
- **AutoIt has no exception mechanism.** If a handler hits a fatal error (bad subscript,
  divide by zero), the script stops; no UDF can intercept that. The `@error = 10` path
  covers handlers that could not be *called*, not handlers that crash *while running*.

## 11. Limits, named

| Limit | Value | Consequence |
|---|---|---|
| Handler arity | 0, 1 or 2 parameters | a handler needing more must read a global or a member of `$vData` |
| Pending queue | 1000 (`$__g_WinEvent_iQueueMax`) | `_WinEvent_Post` returns `@error = 9`; nothing is silently dropped |
| Journal | 5000 rows (`$__g_WinEvent_iJournalMax`) | oldest rows are evicted and counted; `0` disables it |
| Dead letters | 200 (`_WinEvent_DeadMax`) | oldest evicted and counted |
| Event names | case-insensitive text, `*` and `?` are wildcards | a literal name containing `*` cannot be subscribed to exactly |
| Source names | `[A-Za-z0-9 ._-]`, 1-255 characters, no reserved Windows names | other scripts cannot register the name they want |
| Source registration | writes `HKLM`, needs administrator rights | deploy through an installer, or run unelevated and keep the default source |
| Ownership of a source | remembered per process | two processes cannot both claim cleanup of one source |
| Background pump | `AdlibRegister` | only runs where AutoIt yields; a busy loop needs `_WinEvent_Process` |
| Scope | single process | no named pipe, no mutex, no cross-script dispatch |
| Duplicate registration | refused, `@error = 6` | register the same callback for two names, not twice for one |

## 12. How this package was verified

Not a claim of "it looked fine" - the numbers, all measured on the machine used for this
release (the gate was replayed on 2026-11-18; the one elevated run dates from 2026-11-17):

| Check | Result |
|---|---|
| `Au3Check -w 1` and `-w 3` on the UDF | `rc = 0` both, on the shipped file as well as on the working copy |
| Function census (`census.awk`) | 55 functions (26 public, 29 internal), 55 listed, 0 missing header field, 0 ghost, 0 duplicate, every `Syntax` line equal to the real signature |
| Gate, x86 interpreter | 28 entries, all `rc = 0`, `RESULT ok`, column-literal guard empty |
| Gate, x64 interpreter | same 28 entries, all `rc = 0` |
| Elevated registry probe (`probe13`) | `RESULT ok=9 fail=0` - the `HKLM` path actually executed with administrator rights, machine left clean |
| Coexistence with `<EventLog.au3>` (`probe10`) | an entry written by `_WinEvent_Write` read back by `_EventLog__Read` in the same process: `scanned=25 mine=2` |
| Every code listing in this guide and in `README.md` (`probe15`) | 11 listings, `RESULT ok=11 fail=0`, output byte-identical on x86 and x64 |
| Self-sufficiency of the shipped file (`probe16`, against the UDF extracted from the zip) | `RESULT ok=12 fail=0` on both bitnesses: lifecycle, dispatch, queue, dead letters, export, event-log write, guards, shutdown |
| The shipped example, run from the extracted archive | `rc = 0` and `RESULT ok` on both bitnesses |
| The shipped archive | 6 files, each byte-identical to the copy the gate ran against; nothing else inside |

Throughput, as measured by the gate on the machine used for this release, not a promise
for yours: 1000 events posted in roughly 57-70 ms and drained in roughly 36-136 ms with
one handler each and the journal on; 2000 posts in about 130 ms, which is the shape that
matters - the cost per event stays flat because the queue, the journal and the
dead-letter store are ring buffers. The pre-1.2 build was quadratic on the same box
(1000 pushes: 905 ms, 1000 drains: 3313 ms).
