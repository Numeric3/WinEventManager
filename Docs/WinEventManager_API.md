# WinEventManager 1.4.1 - API reference

26 public functions. Everything below is the contract the code implements; the return
values and `@error` numbers were executed and printed in `probe15.au3` (see
`WinEventManager_Guide.md`, section "How this package was verified").

Include the file once, call `_WinEvent_Startup()` first and `_WinEvent_Shutdown()` on exit.

```autoit
#include <WinEventManager.au3>
```

## Contents

| Group | Functions |
|---|---|
| Lifecycle | `_WinEvent_Startup`, `_WinEvent_Shutdown`, `_WinEvent_IsInitialized` |
| Windows Event Log | `_WinEvent_RegisterSource`, `_WinEvent_UnregisterSource`, `_WinEvent_Write` |
| Handlers | `_WinEvent_RegisterHandler`, `_WinEvent_UnregisterHandler`, `_WinEvent_UnregisterHandlerById` |
| Dispatch | `_WinEvent_Trigger`, `_WinEvent_Post`, `_WinEvent_Queued`, `_WinEvent_Process` |
| Reliability | `_WinEvent_RetryLimit`, `_WinEvent_DeadMax`, `_WinEvent_DeadLettered`, `_WinEvent_DeadLetter`, `_WinEvent_Redeadmit`, `_WinEvent_ClearDeadLetters` |
| History | `_WinEvent_Journal`, `_WinEvent_ClearJournal`, `_WinEvent_SaveToFile` |
| Background and diagnostics | `_WinEvent_EnableAdlib`, `_WinEvent_DisableAdlib`, `_WinEvent_GetLastError`, `_WinEvent_GetLastErrorMsg` |

---

## Lifecycle

### _WinEvent_Startup

Initializes the WinEventManager UDF. Must be called before any other function.

    _WinEvent_Startup()

- Parameters: none.
- Returns: `True` on success; `False` and `@error` set on failure.
- Opens `advapi32.dll` and sizes the pending queue to `$__g_WinEvent_iQueueMax`.
- Calling it again while already started returns `True` with `@error = 0` and does not
  reset anything.

### _WinEvent_Shutdown

Releases all resources, closes handles, clears queues and handlers.

    _WinEvent_Shutdown()

- Parameters: none.
- Returns: `True` (also when the UDF was never started: `@error = 0`, nothing to undo).
- Disables the background pump, closes the DLL handle, empties the handler table, the
  pending queue, the journal and the dead-letter store, and resets the recorded error.
- Safe to register with `OnAutoItExitRegister` even if the script also calls it directly:
  the second call is a no-op.

### _WinEvent_IsInitialized

Indicates whether the UDF has been started.

    _WinEvent_IsInitialized()

- Parameters: none.
- Returns: `True` after `_WinEvent_Startup` succeeded and before `_WinEvent_Shutdown`,
  `False` otherwise. This function never fails.

---

## Windows Event Log

### _WinEvent_RegisterSource

Registers a custom event source in the Windows registry and makes it the default source
used by `_WinEvent_Write`.

    _WinEvent_RegisterSource($sSource[, $sLogFile = "Application"])

- `$sSource` - Name of the event source to register. Accepted characters are letters,
  digits, space, dot, underscore and hyphen, 1 to 255 of them. Names Windows owns
  (`EventLog`, `Application Error`, anything `Microsoft-Windows-...`) are refused.
- `$sLogFile` - [optional] Event log name (default `Application`), same charset.
- Returns on success: `True`, and `@extended` tells what happened to the key:
  `0` = this process created it, `1` = it already existed with this UDF's message file
  and was re-written.
- Returns on failure: `False` and `@error`:

| `@error` | Meaning |
|---|---|
| 2 | not initialized |
| 3 | invalid parameter |
| 4 | registry call failed (`@extended` holds the LSTATUS) |
| 6 | the name exists and belongs to another application; its registry values were left untouched (`@extended = 2`) |
| 8 | administrator privileges missing |
| 11 | name outside the accepted charset |
| 12 | reserved source name |

- The name is validated **before** the privilege check and before any registry call, so a
  rejected name never reaches the registry. Writing to `HKLM` requires administrator rights.
- Related: `_WinEvent_UnregisterSource`, `_WinEvent_Write`.

### _WinEvent_UnregisterSource

Removes an event source from the registry. Refuses anything this process did not register,
and anything Windows owns.

    _WinEvent_UnregisterSource($sSource[, $sLogFile = "Application"])

- `$sSource` - Name previously given to `_WinEvent_RegisterSource`.
- `$sLogFile` - [optional] Event log name (default `Application`).
- Returns on success: `True`, `@extended` = number of registry keys deleted.
- Returns on failure: `False` and `@error`:

| `@error` | Meaning |
|---|---|
| 2 | not initialized |
| 4 | registry call failed (`@extended` holds the LSTATUS, `2` = `ERROR_FILE_NOT_FOUND`) |
| 8 | administrator privileges missing |
| 11 | name outside the accepted charset |
| 12 | reserved source name |
| 13 | this process never registered that source |

- Ownership is per process. A source registered by an installer in a previous run is
  refused unless its `EventMessageFile` is the one this UDF writes.
- Deleting an arbitrary sub-key of the EventLog tree used to reach system sources such as
  `Application Error`; it is now refused by name.
- Related: `_WinEvent_RegisterSource`, `_WinEvent_Write`.

### _WinEvent_Write

Writes an entry to the Windows Event Log.

    _WinEvent_Write($sMessage[, $sSource = ""[, $iType = $WINEVENT_TYPE_INFORMATION[,
        $iCategory = 0[, $iEventID = 1000[, $sLogFile = ""]]]]])

- `$sMessage` - Message text.
- `$sSource` - [optional] Source name. Empty = the source this UDF last registered, or
  `AutoItScript` when `_WinEvent_RegisterSource` was never called.
- `$iType` - [optional] One of the `$WINEVENT_TYPE_*` constants (0, 1, 2, 4, 8, 16). The
  `$EVENTLOG_*` constants of the standard `<EventLog.au3>` hold the same values and work
  here too.
- `$iCategory` - [optional] Event category.
- `$iEventID` - [optional] Event identifier.
- `$sLogFile` - [optional] Log name (default `Application`).
- Returns on success: `True`.
- Returns on failure: `False` and `@error`: `2` not started, `3` empty or non-string
  message, `5` `RegisterEventSourceW` or `ReportEventW` refused.
- No administrator rights are needed to write, only to register a source in the registry.
- Related: `_WinEvent_RegisterSource`.

---

## Handlers

### _WinEvent_RegisterHandler

Registers a callback for an event name, and returns the stable ID that identifies this
registration for the whole life of the handler.

    _WinEvent_RegisterHandler($sEventName, $vCallback[, $iPriority = 0[, $iParams = 2[, $bOnce = False]]])

- `$sEventName` - Name of the custom event. Two characters are wildcards when the name
  contains them: `*` stands for any run of characters and `?` for a single character, so
  `Audit.*` fires for `Audit.Logon`, `Audit.Logoff`, ... The comparison is
  case-insensitive, like every AutoIt `=` on strings. A masked registration is removed by
  its ID or by giving the same mask text to `_WinEvent_UnregisterHandler`.
- `$vCallback` - Function name (string) or function reference.
- `$iPriority` - [optional] Higher priority is invoked first; equal priority keeps
  registration order.
- `$iParams` - [optional] Parameters the handler declares:

| `$iParams` | Handler signature |
|---|---|
| 0 | `Func H()` |
| 1 | `Func H($sEventName)` |
| 2 | `Func H($sEventName, $vData)` (default) |

- `$bOnce` - [optional] `True` = the handler is removed by the UDF right after it has run
  once (default `False`). "Run once" counts the attempts it could not be called too, so a
  broken one-shot cannot stay armed forever.
- Returns on success: the handler ID, a number that never changes while the handler is
  registered and is never handed to another handler.
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid parameter,
  `6` already registered.
- An unknown function name is not rejected here (it cannot be probed without calling it):
  `_WinEvent_Trigger` then reports `@error 10`.
- One registration = one ID, even when the same callback is registered for two events.
  Registering the same callback twice for the same name is refused with `@error 6`.
- Related: `_WinEvent_UnregisterHandler`, `_WinEvent_UnregisterHandlerById`, `_WinEvent_Trigger`.

### _WinEvent_UnregisterHandler

Removes one or all handlers registered for an event name.

    _WinEvent_UnregisterHandler($sEventName[, $vCallback = ""])

- `$sEventName` - Name the handler was registered under. A wildcard registration
  (`Audit.*`) is matched by that exact text: the stars are not expanded here, use
  `_WinEvent_UnregisterHandlerById` to drop masked handlers one by one.
- `$vCallback` - [optional] Specific callback to remove. Empty = remove ALL.
- Returns on success: number of handlers removed (`@extended` holds the same count).
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid name,
  `7` nothing matched.
- Related: `_WinEvent_RegisterHandler`, `_WinEvent_UnregisterHandlerById`.

### _WinEvent_UnregisterHandlerById

Removes the handler carrying a handler ID returned by `_WinEvent_RegisterHandler`.

    _WinEvent_UnregisterHandlerById($iHandlerId)

- `$iHandlerId` - the ID returned at registration time.
- Returns on success: `1` (the handler is gone).
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid ID,
  `7` no registered handler carries that ID - which is also the case for an ID already
  removed, including by its own `$bOnce` flag.
- The only way to remove a masked registration precisely, and the way to drop a handler
  when several callbacks share one event name without naming the callback.
- Related: `_WinEvent_RegisterHandler`, `_WinEvent_UnregisterHandler`.

---

## Dispatch

### _WinEvent_Trigger

Synchronously invokes every enabled registration matching an event name, including the
wildcard ones made with `_WinEvent_RegisterHandler`.

    _WinEvent_Trigger($sEventName[, $vData = ""])

- `$sEventName` - Name of the event to raise.
- `$vData` - Value handed to every matching handler as its second parameter (default `""`).
- Returns on success: number of handlers that ran (`0` when none is registered, which is
  **not** an error).
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid name.
  `@error 10` (callback) = at least one handler could not be called, `@extended` then
  holds the number of failures.
- A handler that returns the literal `False` refuses the event; it is then not counted
  among the handlers that ran, the event is retried as many times as
  `_WinEvent_RetryLimit` allows, and if nothing takes it, it ends up in the dead-letter
  store (`_WinEvent_DeadLettered`). Returning nothing, `0` or `""` is **not** a refusal -
  only the Boolean `False` is.
- Related: `_WinEvent_RegisterHandler`, `_WinEvent_Post`, `_WinEvent_RetryLimit`,
  `_WinEvent_DeadLettered`.

### _WinEvent_Post

Asynchronously posts an event to the internal queue.

    _WinEvent_Post($sEventName[, $vData = ""])

- `$sEventName` - Name of the event to queue.
- `$vData` - Value delivered to the handlers later, when the queue is pumped (default `""`).
  Masked registrations match at pumping time, exactly like with `_WinEvent_Trigger`.
- Returns on success: `True`.
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid event name,
  `9` queue full.

### _WinEvent_Queued

Returns how many posted events are waiting to be processed.

    _WinEvent_Queued()

- Parameters: none.
- Returns: number of pending events (`0` when the queue is empty).

### _WinEvent_Process

Processes (dispatches) pending events from the internal queue.

    _WinEvent_Process([$iMaxEvents = 0])

- `$iMaxEvents` - [optional] Maximum events to process (`0` = all).
- Returns: number of events processed (`0` = nothing was pending).
- Returns on failure: `0` and `@error`: `2` not initialized. `@error 10` (callback) = at
  least one handler could not be called, `@extended` then holds how many events were
  affected.
- `$iMaxEvents` counts deliveries, not distinct events: with `_WinEvent_RetryLimit` above
  `0`, an event that keeps failing is retried inside this call and each attempt uses one
  of the budget. An event nobody takes after those attempts leaves the queue for the
  dead-letter store, so the queue always drains and no event disappears without a trace.

---

## Reliability

### _WinEvent_RetryLimit

Reads or sets how many EXTRA delivery attempts an event gets before it is parked in the
dead-letter store.

    _WinEvent_RetryLimit([$iNew = -1])

- `$iNew` - [optional] New limit (`0` = deliver once, which is the default and the
  behaviour of every earlier version). Left out or negative = read only.
- Returns on success: the limit in force after the call.
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid value.
- A retry re-runs the handlers immediately, which is what a handler failing on a
  transient condition (a locked file, a busy device) needs. It does not wait for the next
  pump; use `_WinEvent_Redeadmit` for that. Each attempt journals its own `DISPATCHED`
  row, so the export shows how many times an event was tried.
- Related: `_WinEvent_DeadLettered`, `_WinEvent_Redeadmit`, `_WinEvent_Trigger`,
  `_WinEvent_Process`.

### _WinEvent_DeadMax

Reads or sets how many dead letters the store keeps before dropping the oldest.

    _WinEvent_DeadMax([$iNew = -1])

- `$iNew` - [optional] New capacity (`1` or more). Left out = read only.
- Returns on success: the capacity in force after the call.
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid value.
- Shrinking the capacity does not delete the rows already stored; the next overflow evicts
  them, and `_WinEvent_DeadLettered` reports how many were dropped.
- Related: `_WinEvent_DeadLettered`, `_WinEvent_ClearDeadLetters`.

### _WinEvent_DeadLettered

Returns how many events are waiting in the dead-letter store.

    _WinEvent_DeadLettered()

- Parameters: none.
- Returns on success: number of stored events (`0` = nothing was lost), and `@extended` =
  number of dead letters evicted because the store was full.
- Returns on failure: `False` and `@error`: `2` not initialized.
- Related: `_WinEvent_DeadLetter`, `_WinEvent_Redeadmit`, `_WinEvent_ClearDeadLetters`.

### _WinEvent_DeadLetter

Reads one dead letter, oldest first.

    _WinEvent_DeadLetter($iIndex)

- `$iIndex` - 1-based position, `1` = the oldest event nobody took.
- Returns on success: an array of 5 elements:

| Index | Content |
|---|---|
| `[0]` | stamp of the failed delivery (`YYYY-MM-DD HH:MM:SS.mmm`) |
| `[1]` | event name |
| `[2]` | payload, exactly as it was posted (an array stays an array) |
| `[3]` | reason, such as `uncallable=1 refused=2` |
| `[4]` | delivery attempts spent on it |

- Returns on failure: `0` (not an array) and `@error`: `2` not initialized, `3` invalid
  index, `7` nothing at that index.
- An array payload has to be copied out of the row before it can be indexed:
  `$p = $aDead[2]` then `$p[0]`. AutoIt reads `$aDead[2][0]` as a two-dimensional
  subscript and stops with "subscript dimension range exceeded" (measured).
- Related: `_WinEvent_DeadLettered`, `_WinEvent_Redeadmit`, `_WinEvent_SaveToFile`.

### _WinEvent_Redeadmit

Puts dead letters back into the pending queue, oldest first, with their payload intact and
their attempt counter reset.

    _WinEvent_Redeadmit([$iMax = 0])

- `$iMax` - [optional] Maximum events to re-admit (`0` = all of them).
- Returns on success: number of events put back in the queue (`@error 0`).
- Returns on failure: `0` and `@error`: `2` not initialized, `3` invalid limit,
  `7` the store is empty. `9` = the pending queue filled up: the count returned says how
  many got in, the rest stay in the dead-letter store for the next call.
- This is the delayed-retry path: call it from the pump loop once the condition that made
  the handlers fail is gone (file unlocked, link back up). The re-admitted events go to
  the tail, behind anything already queued.
- Related: `_WinEvent_DeadLettered`, `_WinEvent_DeadLetter`, `_WinEvent_Process`,
  `_WinEvent_Queued`.

### _WinEvent_ClearDeadLetters

Forgets every dead letter and the eviction counter that goes with them.

    _WinEvent_ClearDeadLetters()

- Parameters: none.
- Returns on success: number of events cleared.
- Returns on failure: `False` and `@error`: `2` not initialized.
- Related: `_WinEvent_DeadLettered`, `_WinEvent_Redeadmit`, `_WinEvent_ClearJournal`.

---

## History

### _WinEvent_Journal

Returns how many events the journal still holds. The journal records every event that
reached a handler (`POSTED` by `_WinEvent_Post`, `DISPATCHED` by `_WinEvent_Trigger` or
`_WinEvent_Process`), so it keeps the history the queue itself loses when an event is
popped.

    _WinEvent_Journal()

- Parameters: none.
- Returns on success: number of journaled rows, and `@extended` = rows dropped because the
  journal was full (`$__g_WinEvent_iJournalMax`).
- Related: `_WinEvent_SaveToFile`, `_WinEvent_ClearJournal`, `_WinEvent_Queued`.

### _WinEvent_ClearJournal

Forgets every journaled row without touching the pending queue.

    _WinEvent_ClearJournal()

- Parameters: none.
- Returns on success: number of rows cleared.
- Returns on failure: `False` and `@error`: `2` not initialized.
- Related: `_WinEvent_Journal`, `_WinEvent_SaveToFile`.

### _WinEvent_SaveToFile

Writes the pending queue, the journal and the dead letters to a pipe-separated text file.

    _WinEvent_SaveToFile($sFilePath[, $sMode = "a"[, $iWhat = 3]])

- `$sFilePath` - File to write.
- `$sMode` - [optional] `"a"` to append (default), `"w"` to overwrite.
- `$iWhat` - [optional] bit flags added together: `1` = pending queue, `2` = journal,
  `4` = dead letters, `3` = queue + journal (default), `7` = everything.
- Returns on success: `True`, `@extended` = number of data rows written.
- Returns on failure: `False` and `@error`: `2` not initialized, `3` invalid path,
  `5` the file could not be opened.
- Format: one line per record, `timestamp|state|event|data|detail`.

| State | Meaning |
|---|---|
| `PENDING` | still in the queue; `detail` holds its age in milliseconds |
| `POSTED` | journal row written when the event entered the queue |
| `DISPATCHED` | journal row written when the event reached the handlers |
| `DEAD` | dead letter; `detail` holds `attempts=` plus the reason |

  Structural lines start with `[` or `===` and never with a timestamp, so a parser can
  skip them. Backslash, pipe and line breaks inside a field are escaped as `\\`, `\|`,
  `\r`, `\n`; an array given as `$vData` is written as `[a, b]` instead of nothing.
- The queue only holds what has not been dispatched yet; the journal is what remembers the
  events that already ran.
- Related: `_WinEvent_Journal`, `_WinEvent_ClearJournal`, `_WinEvent_Process`.

---

## Background pumping and diagnostics

### _WinEvent_EnableAdlib

Enables automatic background queue processing via `AdlibRegister`.

    _WinEvent_EnableAdlib([$iInterval = 100])

- `$iInterval` - Milliseconds between background pumps (default 100). The value is
  truncated with `Int()`; anything below 25 ms falls back to 100 ms because AutoIt clamps
  such intervals anyway.
- Returns on success: `True`. Already active: `True` with `@error 0`, the interval is not
  changed.
- Returns on failure: `False` and `@error`: `2` not initialized, `5` `AdlibRegister` failed.
- An Adlib callback only runs where AutoIt yields: inside `Sleep`, a `GUIGetMsg` wait or
  any other blocking call. A script that computes without yielding never pumps.

### _WinEvent_DisableAdlib

Disables automatic background queue processing.

    _WinEvent_DisableAdlib()

- Parameters: none.
- Returns: always `True` with `@error` set to `$WINEVENT_OK`, even when no background pump
  was active.

### _WinEvent_GetLastError

Returns the last error code set by the UDF.

    _WinEvent_GetLastError()

- Parameters: none.
- Returns: the code of the last failure recorded by this UDF, `$WINEVENT_OK` (`0`) when
  nothing failed since `_WinEvent_Startup`. This function never fails.
- A successful call does **not** clear it; only `_WinEvent_Startup` and
  `_WinEvent_Shutdown` do.

### _WinEvent_GetLastErrorMsg

Returns the last error message set by the UDF.

    _WinEvent_GetLastErrorMsg()

- Parameters: none.
- Returns: the message of the last failure recorded by this UDF, `""` when nothing failed.
  Same rule as `_WinEvent_GetLastError`: a success does not clear it. Never fails.

---

## Constants

| Constant | Value | Use |
|---|---|---|
| `$WINEVENT_OK` | 0 | no error |
| `$WINEVENT_ERR_GENERAL` | 1 | general failure |
| `$WINEVENT_ERR_NOT_INIT` | 2 | called before `_WinEvent_Startup` |
| `$WINEVENT_ERR_INVALID_PARAM` | 3 | invalid parameter |
| `$WINEVENT_ERR_REGISTRY` | 4 | registry call failed |
| `$WINEVENT_ERR_API_CALL` | 5 | Win32 call refused (`advapi32`, `AdlibRegister`, file open) |
| `$WINEVENT_ERR_ALREADY_EXISTS` | 6 | handler or source already registered |
| `$WINEVENT_ERR_NOT_FOUND` | 7 | nothing matched that name, ID, index or store |
| `$WINEVENT_ERR_ACCESS_DENIED` | 8 | administrator privileges missing |
| `$WINEVENT_ERR_QUEUE_FULL` | 9 | pending queue at `$__g_WinEvent_iQueueMax` |
| `$WINEVENT_ERR_CALLBACK` | 10 | a handler could not be called |
| `$WINEVENT_ERR_BAD_NAME` | 11 | source or log name outside the accepted charset |
| `$WINEVENT_ERR_RESERVED_SOURCE` | 12 | a source Windows owns, never registered or deleted here |
| `$WINEVENT_ERR_NOT_OURS` | 13 | this process did not register that source |

Event types, written to the Windows Event Log:

| Constant | Value |
|---|---|
| `$WINEVENT_TYPE_SUCCESS` | 0 |
| `$WINEVENT_TYPE_ERROR` | 1 |
| `$WINEVENT_TYPE_WARNING` | 2 |
| `$WINEVENT_TYPE_INFORMATION` | 4 |
| `$WINEVENT_TYPE_AUDIT_SUCCESS` | 8 |
| `$WINEVENT_TYPE_AUDIT_FAILURE` | 16 |

The values are the `winbase.h` `EVENTLOG_*` flags, so the `$EVENTLOG_*` constants of the
standard `<EventLog.au3>` can be passed to `_WinEvent_Write` as-is. This UDF keeps its own
names because `<EventLog.au3>` declares those six as `Global Const`, and two `Global Const`
with the same name kill a script at load time.

Other public constants:

| Constant | Value |
|---|---|
| `$WINEVENT_DEFAULT_MESSAGE_FILE` | `%SystemRoot%\System32\eventlog.dll` - the `EventMessageFile` this UDF writes; a source found with any other value is somebody else's |
| `$WINEVENT_RESERVED_SOURCES` | Piped list of names and prefixes this UDF never registers or deletes |
| `$WINEVENT_REG_BASE` | `SYSTEM\CurrentControlSet\Services\EventLog` |

## Tunables

Set these after the `#include` and before `_WinEvent_Startup`.

| Global | Default | Effect |
|---|---|---|
| `$__g_WinEvent_iQueueMax` | 1000 | pending events held at once; a larger value is applied at startup |
| `$__g_WinEvent_iJournalMax` | 5000 | journal rows kept, oldest dropped when full; `0` turns the journal off and costs nothing |
| `$__g_WinEvent_iDeadMax` | 200 | dead letters kept, oldest evicted when full; also settable at any time with `_WinEvent_DeadMax` |

The handler table, queue, journal and dead-letter store are internal
(`$__g_WinEvent_aHandlers`, `$__g_WinEvent_aQueue`, `$__g_WinEvent_aJournal`,
`$__g_WinEvent_aDead`). Read them if you must debug, never resize them: every resize has
to go through `$WINEVENT_H_COLS` / `$WINEVENT_D_COLS` or the table is rebuilt narrower and
columns are silently lost.
