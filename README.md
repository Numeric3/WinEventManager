# WinEventManager 1.4.1

A Windows Event Log writer and an in-process event bus for AutoIt, in one file.

- Writes to the system event log through `advapi32.dll` (`ReportEventW`), with an optional
  registered source, and refuses to touch any source Windows owns.
- Dispatches your own named events to prioritised callbacks: `*` and `?` subscriptions,
  one-shot handlers, stable handler IDs, a bounded queue, refusal with a retry budget, a
  dead-letter store, and a journal you can export.
- One `.au3`, no companion UDF, no DLL to ship, `#include-once`. Verified on the x86 and
  the x64 interpreter.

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

```
Job.Done -> report.pdf
```

## Requirements

| | |
|---|---|
| AutoIt | 3.3.14.0 or higher |
| Operating system | Windows (the Event Log half calls `advapi32.dll`) |
| Bitness | works as is on x86 and x64 |
| Administrator rights | only for `_WinEvent_RegisterSource` / `_WinEvent_UnregisterSource`, which write `HKLM`. Writing entries needs none |
| Other UDFs, DLLs, installers | none |

## Install

Copy `Include\WinEventManager.au3` into your AutoIt `Include` directory (or next to your
script and `#include ".\WinEventManager.au3"`). Call `_WinEvent_Startup()` once, and
`_WinEvent_Shutdown()` on exit - registering it with `OnAutoItExitRegister` is enough.

Before you install anything, run `Examples\WinEventManager_Example.au3` from the extracted
folder: it includes `../Include/WinEventManager.au3`, so it works in place. It walks the
eleven public paths that need no administrator rights (startup, priorities, handler
signatures, one-shot, `*` and `?` subscriptions, handler IDs, queue, refusal / retry /
dead letters / re-admission, journal and export, named errors, background pumping, one
Windows Event Log entry), writes `WinEventManager_Example.log` next to itself, and ends
with `RESULT ok`. `_WinEvent_RegisterSource` is the one path it only describes: it writes
under `HKLM` and needs an elevated process.

## What you get

| Need | Function |
|---|---|
| Log something in the Windows event log | `_WinEvent_Write` |
| Own a source name in the registry, and clean it up safely | `_WinEvent_RegisterSource`, `_WinEvent_UnregisterSource` |
| React to a named event | `_WinEvent_RegisterHandler`, `_WinEvent_UnregisterHandler`, `_WinEvent_UnregisterHandlerById` |
| Deliver now | `_WinEvent_Trigger` |
| Deliver later, from a pump | `_WinEvent_Post`, `_WinEvent_Process`, `_WinEvent_Queued`, `_WinEvent_EnableAdlib` |
| Retry what failed, keep what nobody took | `_WinEvent_RetryLimit`, `_WinEvent_DeadLettered`, `_WinEvent_DeadLetter`, `_WinEvent_Redeadmit`, `_WinEvent_DeadMax`, `_WinEvent_ClearDeadLetters` |
| Keep and export the history | `_WinEvent_Journal`, `_WinEvent_ClearJournal`, `_WinEvent_SaveToFile` |
| Find out what went wrong | `@error` + `@extended` on every call, `_WinEvent_GetLastError`, `_WinEvent_GetLastErrorMsg`, `_WinEvent_IsInitialized` |

Handler order is by priority (highest first, registration order breaking ties), names are
case-insensitive, `*` and `?` work in a subscription, a handler can be armed once, and a
handler that returns the literal `False` refuses the event so it can be retried or
dead-lettered instead of disappearing.

## Package contents

```
WinEventManager/
    README.md
    Include/WinEventManager.au3
    Examples/WinEventManager_Example.au3
    Docs/WinEventManager_Guide.md
    Docs/WinEventManager_API.md
    Docs/WinEventManager_Changelog.md
```

- **`Examples/WinEventManager_Example.au3`** - one runnable program that exercises the
  eleven public paths that do not need elevation, and prints `RESULT ok` at the end.
- **`Docs/WinEventManager_Guide.md`** - the narrative: dispatch model, refusal / retry /
  dead letters, journal and export format, the registry rules, behaviour inside a handler,
  every limit named, and the evidence behind the release. All code in it was executed.
- **`Docs/WinEventManager_API.md`** - the 26 public functions one by one: syntax, every
  parameter, every `@error` and `@extended` value, plus the constants and the tunables.
- **`Docs/WinEventManager_Changelog.md`** - 1.1.0 to 1.4.1, with the measured number each
  fix replaced.

## Status of this build

Re-measured on 2026-11-18 against the file inside this archive.

| Check | Result |
|---|---|
| `Au3Check -w 1` and `-w 3` | `rc = 0` on both |
| Gate on x86 and on x64 | 28 entries each, all `rc = 0` |
| Registry path run as administrator | `RESULT ok=9 fail=0`, machine left clean |
| Reads back through the standard `<EventLog.au3>` in the same process | verified |
| Documentation listings | 11 listings, `RESULT ok=11 fail=0`, identical output on both bitnesses |
| The UDF extracted from this zip, run alone | `RESULT ok=12 fail=0` on both bitnesses |
| The shipped example, run from the extracted zip | `rc = 0`, `RESULT ok`, both bitnesses |

Read the "Limits, named" table in the guide before you rely on it: handler arity stops at
2 parameters, the queue holds 1000 pending events (tunable, `@error = 9` when full), the
journal 5000 rows, the dead-letter store 200, background pumping only runs where AutoIt
yields, and the whole thing is one-process wide - it is not a listener for OS events and it
does not read the event log.

## Author

Numeric1. Version 1.4.1, 2026-11-18.
