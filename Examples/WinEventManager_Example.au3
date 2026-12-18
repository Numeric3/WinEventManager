#cs ============================================================================
 WinEventManager - complete example

 Every public path that does not need administrator rights:
   1. Startup / IsInitialized / Shutdown
   2. Custom events, priorities and handler signatures
   3. One-shot handlers: by hand, or armed at registration
   4. Subscriptions with * and ? wildcards
   5. Stable handler IDs and removal by ID
   6. Queued events: Post / Process / Queued
   7. Refusal, retry budget, dead letters and re-admission
   8. The journal and the file export (pending / journal / dead letters)
   9. Named errors from a rejected call
  10. Background pumping through Adlib
  11. A Windows Event Log entry written through the built-in source

 _WinEvent_RegisterSource writes under HKLM and needs an elevated process, so it
 is only mentioned at the end.

 Run it from a console to see the output:
   AutoIt3.exe /ErrorStdOut WinEventManager_Example.au3
#ce =============================================================================

#include "../Include/WinEventManager.au3"

Global $__iFlakyTries = 0

Example_Main()

Func Example_Main()
	ConsoleWrite("=== WinEventManager example ===" & @CRLF)

	; ------------------------------------------------------------------- 1. Startup
	_WinEvent_Startup()
	ConsoleWrite("initialized            = " & _WinEvent_IsInitialized() & @CRLF)

	; -------------------------------------------------- 2. Handlers and priority
	; $iParams must match the number of parameters the handler declares, because
	; AutoIt cannot inspect a callback before calling it. Highest priority first.
	_WinEvent_RegisterHandler("Score", "_Hd_Score", 50, 2)
	_WinEvent_RegisterHandler("Score", "_Hd_Log", 10, 2)
	_WinEvent_RegisterHandler("Score", "_Hd_Audit", 0, 0)
	_WinEvent_RegisterHandler("Ping", "_Hd_OneShot", 0, 1) ; $iParams 1 = the handler gets the event name

	Local $iRan = _WinEvent_Trigger("Score", 42)
	ConsoleWrite("Score handlers called  = " & $iRan & @CRLF)

	; --------------------------------------------------------------- 3. One-shot
	$iRan = _WinEvent_Trigger("Ping", "first call")
	Local $iRan2 = _WinEvent_Trigger("Ping", "second call")
	ConsoleWrite("Ping first / second    = " & $iRan & " / " & $iRan2 & " (the handler removed itself)" & @CRLF)

	; $bOnce arms the same behaviour at registration: the UDF removes the handler
	; after its first delivery, so the handler body stays free of unsubscribe calls.
	_WinEvent_RegisterHandler("Boot", "_Hd_Once", 0, 2, True)
	_WinEvent_Trigger("Boot", "one")
	$iRan = _WinEvent_Trigger("Boot", "two")
	ConsoleWrite("Boot first / second    = 1 / " & $iRan & ", $bOnce armed" & @CRLF)

	; ----------------------------------------------------------- 4. Wildcards
	; A name containing * or ? becomes a subscription to a pattern instead of one
	; exact event name. "*" is any run of characters, "?" exactly one.
	_WinEvent_RegisterHandler("Audit.*", "_Hd_Mask", 0, 2)
	_WinEvent_RegisterHandler("Tick.?", "_Hd_Mask", 0, 2)
	$iRan = _WinEvent_Trigger("Audit.Login", "alice")
	Local $iRan3 = _WinEvent_Trigger("Audit.Logout", "alice")
	Local $iRan4 = _WinEvent_Trigger("Audit", "no dot, so no match")
	Local $iRan5 = _WinEvent_Trigger("Tick.1", "one character after the dot")
	Local $iRan6 = _WinEvent_Trigger("Tick.12", "two characters, so no match")
	ConsoleWrite("Audit.* matched        = " & ($iRan + $iRan3 + $iRan4) & " of 3, plain Audit = " & $iRan4 & @CRLF)
	ConsoleWrite("Tick.? / Tick.12       = " & $iRan5 & " / " & $iRan6 & @CRLF)

	; ------------------------------------------------------- 5. Stable handler IDs
	; Registration returns an ID that never moves and is never reused, so a handler
	; can be removed by ID even after the table was rebuilt by another removal.
	Local $iIdA = _WinEvent_RegisterHandler("Temp.A", "_Hd_Keep", 0, 2)
	Local $iIdB = _WinEvent_RegisterHandler("Temp.B", "_Hd_Keep", 0, 2)
	_WinEvent_UnregisterHandler("Temp.A") ; the table shifts, ID B survives
	$iRan = _WinEvent_Trigger("Temp.B", "still subscribed")
	ConsoleWrite("ids                    = " & $iIdA & ", " & $iIdB & " -> after removing A, B fired " & $iRan & @CRLF)
	$iRan = _WinEvent_UnregisterHandlerById($iIdB)
	ConsoleWrite("unregister by id       = " & $iRan & ", unknown id 9999 = " & _WinEvent_UnregisterHandlerById(9999) _
			& " (@error " & @error & ")" & @CRLF)

	; ----------------------------------------------------------- 6. Queued events
	_WinEvent_RegisterHandler("Tick.Main", "_Hd_Tick", 0, 2)
	_WinEvent_Post("Tick.Main", "first")
	_WinEvent_Post("Tick.Main", "second")
	Local $iQueued = _WinEvent_Queued()
	Local $iPumped = _WinEvent_Process(0)
	ConsoleWrite("queued before pump     = " & $iQueued & ", pumped = " & $iPumped & ", left = " & _WinEvent_Queued() & @CRLF)

	; -------------------------------------------- 7. Refusal, retry, dead letters
	; A handler that returns the literal False says "not mine". Only False counts:
	; a handler that returns nothing, 0 or "" is treated as having taken the event.
	_WinEvent_RegisterHandler("Order", "_Hd_Refuse", 0, 2)
	$iRan = _WinEvent_Trigger("Order", "nobody wants it")
	ConsoleWrite("refused event          = invoked " & $iRan & ", dead letters " & _WinEvent_DeadLettered() & @CRLF)

	; A flaky handler is rescued when a retry budget is granted before the trigger.
	_WinEvent_RetryLimit(2)
	_WinEvent_RegisterHandler("Sync", "_Hd_Flaky", 0, 2)
	$__iFlakyTries = 0
	$iRan = _WinEvent_Trigger("Sync", "succeeds on the third attempt")
	Local $iDead1 = _WinEvent_DeadLettered()
	Local $iDropped = @extended
	ConsoleWrite("flaky with retry 2     = invoked " & $iRan & ", attempts " & $__iFlakyTries & ", dead letters " & $iDead1 & @CRLF)

	; The store is bounded and oldest-first, so the reason and the attempt count can be read back.
	Local $aRow = _WinEvent_DeadLetter(1)
	If IsArray($aRow) Then ConsoleWrite("dead letter 1          = " & $aRow[1] & " / " & $aRow[3] & " / attempts " & $aRow[4] & @CRLF)

	; Re-admission puts the stored events back at the tail of the queue; here a real
	; handler exists for "Order", so the pump delivers them and empties the store.
	Local $iMoved = _WinEvent_Redeadmit()
	_WinEvent_RegisterHandler("Order", "_Hd_Tick", 0, 2)
	$iPumped = _WinEvent_Process()
	ConsoleWrite("re-admitted            = " & $iMoved & ", pumped " & $iPumped & ", dead letters now " & _WinEvent_DeadLettered() & @CRLF)

	; ------------------------------------------------------ 8. Journal and export
	Local $iJournal = _WinEvent_Journal()
	Local $iDropped2 = @extended
	ConsoleWrite("journal records        = " & $iJournal & ", dropped = " & $iDropped2 & @CRLF)

	; $iWhat is a bit mask: 1 pending, 2 journal, 4 dead letters. 7 exports all three.
	Local $sFile = @ScriptDir & "\WinEventManager_Example.log"
	Local $bSaved = _WinEvent_SaveToFile($sFile, "w", 7)
	Local $iLines = @extended
	ConsoleWrite("exported               = " & $bSaved & ", records = " & $iLines & @CRLF)
	ConsoleWrite("file                   = " & $sFile & @CRLF)

	; -------------------------------------------------------------- 9. Named error
	_WinEvent_Post("", "no event name")
	Local $iErr = @error
	ConsoleWrite("empty name             = rv False, @error " & $iErr & _
			" (" & _WinEvent_GetLastErrorMsg() & ")" & @CRLF)

	; -------------------------------------------------------- 10. Background pumping
	_WinEvent_Post("Tick.Main", "pumped by the adlib")
	_WinEvent_EnableAdlib(50)
	Local $iWait = TimerInit()
	While _WinEvent_Queued() > 0 And TimerDiff($iWait) < 2000
		Sleep(20)
	WEnd
	_WinEvent_DisableAdlib()
	ConsoleWrite("left in queue          = " & _WinEvent_Queued() & @CRLF)

	; -------------------------------------------------------- 11. Windows Event Log
	; The default source is "AutoItScript"; _WinEvent_RegisterSource needs administrator rights.
	_WinEvent_Write("WinEventManager example ran successfully.")
	$iErr = @error
	; GetLastError still holds 3: a success does not clear the last error, only Startup and Shutdown do.
	ConsoleWrite("event log entry        = @error " & $iErr & _
			", last error " & _WinEvent_GetLastError() & @CRLF)

	; ----------------------------------------------------------------- 12. Shutdown
	; The handlers, the queue, the journal and the dead letters are cleared; the tuning
	; knobs (retry budget, store capacity) and the handler ID counter survive.
	ConsoleWrite("before shutdown        = dead letters " & _WinEvent_DeadLettered() & _
			", retry limit " & _WinEvent_RetryLimit() & @CRLF)
	_WinEvent_Shutdown()
	ConsoleWrite("initialized            = " & _WinEvent_IsInitialized() & @CRLF)
	ConsoleWrite("RESULT ok" & @CRLF)

	; To sign the entries with your own application name instead of "AutoItScript",
	; run this from an elevated process before writing:
	;   _WinEvent_RegisterSource("MyApp", "Application")
	; and remove it again on exit with _WinEvent_UnregisterSource("MyApp").
EndFunc   ;==>Example_Main

; ---------------------------------------------------------------------- handlers
Func _Hd_Score($sEventName, $vData)
	ConsoleWrite("  [priority 50]  " & $sEventName & " sees " & $vData & @CRLF)
EndFunc   ;==>_Hd_Score

Func _Hd_Log($sEventName, $vData)
	ConsoleWrite("  [priority 10]  " & $sEventName & " sees " & $vData & @CRLF)
EndFunc   ;==>_Hd_Log

Func _Hd_Audit()
	ConsoleWrite("  [priority 0]   this handler declares no parameter at all" & @CRLF)
EndFunc   ;==>_Hd_Audit

Func _Hd_Tick($sEventName, $vData)
	ConsoleWrite("  [tick]         " & $sEventName & " delivered " & $vData & @CRLF)
EndFunc   ;==>_Hd_Tick

Func _Hd_OneShot($sEventName)
	ConsoleWrite("  [ping]         one-shot ran, $iParams 1 means it receives the event name: " & $sEventName & @CRLF)
	_WinEvent_UnregisterHandler("Ping", "_Hd_OneShot")
EndFunc   ;==>_Hd_OneShot

Func _Hd_Once($sEventName, $vData)
	ConsoleWrite("  [boot]         armed one-shot at registration ran with " & $vData & @CRLF)
EndFunc   ;==>_Hd_Once

Func _Hd_Mask($sEventName, $vData)
	ConsoleWrite("  [mask]         " & $sEventName & " matched the pattern, data " & $vData & @CRLF)
EndFunc   ;==>_Hd_Mask

Func _Hd_Keep($sEventName, $vData)
	ConsoleWrite("  [keep]         " & $sEventName & " still subscribed for " & $vData & @CRLF)
EndFunc   ;==>_Hd_Keep

Func _Hd_Refuse($sEventName, $vData)
	ConsoleWrite("  [refuse]       " & $sEventName & " declined " & $vData & @CRLF)
	Return False
EndFunc   ;==>_Hd_Refuse

; Refuses twice, then accepts: the retry budget is what saves the event.
Func _Hd_Flaky($sEventName, $vData)
	$__iFlakyTries += 1
	If $__iFlakyTries < 3 Then Return False
	ConsoleWrite("  [flaky]        accepted on attempt " & $__iFlakyTries & @CRLF)
	Return True
EndFunc   ;==>_Hd_Flaky
