; ==============================================================================
; Cursor.ahk  -  Hiding the mouse cursor when idle: blank system cursors, guard / watchdog, restore
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (14):
;   SetCursorHideEnabled, LoadCursorHideSetting, RunCursorHideLogic, SetCursorIdleHidden,
;   CursorRevealTick, HideTooltipWindows, UpdateCursorVisibility, StartCursorWatchdog,
;   HideSystemCursors, IsSystemCursorBlank, CursorHideGuard, OnSettingChangeMsg, ReblankCursorsSoon,
;   RestoreSystemCursors
; ==============================================================================

SetCursorHideEnabled(val) {
    global Cursor_Hide_Enabled, IniPath
    Cursor_Hide_Enabled := !!val
    try IniWrite(Cursor_Hide_Enabled ? 1 : 0, IniPath, "General", "CursorHide")
    if !Cursor_Hide_Enabled {
        SetCursorIdleHidden(false)
    }
}

LoadCursorHideSetting() {
    global Cursor_Hide_Enabled, IniPath
    try Cursor_Hide_Enabled := (IniRead(IniPath, "General", "CursorHide", Cursor_Hide_Enabled ? "1" : "0") = "1")
}

; Cursor: hides after the idle time and comes back on real mouse movement or a click. Nothing else can hold it
; (no menu / rename check), so it does not depend on anything Explorer or another app is doing.
RunCursorHideLogic(now) {
    global Cursor_Hide_Enabled, isManualPrimaryDimOn, isCursorIdleHidden, lastCursorMoveTick
    deskIdleSec := GetDesktopIdleSec()
    cursorOn := (Cursor_Hide_Enabled && !isManualPrimaryDimOn && deskIdleSec > 0 && !IsCompGameRunning())
    if !cursorOn {
        if isCursorIdleHidden {
            SetCursorIdleHidden(false)
        }
        return
    }
    if ((now - lastCursorMoveTick) >= deskIdleSec * 1000) {
        if !isCursorIdleHidden {
            SetCursorIdleHidden(true)
        }
    } else if isCursorIdleHidden {
        SetCursorIdleHidden(false)
    }
}

SetCursorIdleHidden(hidden) {
    global isCursorIdleHidden
    if (isCursorIdleHidden = hidden) {
        return
    }
        isCursorIdleHidden := hidden
    DebugLogEvent("Idle cursor " (hidden ? "hidden" : "shown"))
    try DebugLogEvent("TRACE idle cursor " (hidden ? "hidden" : "shown") " by: " StrReplace(SubStr(Error("").Stack, 1, 700), "`n", " <- "))
    UpdateCursorVisibility()
}

; Click-only wake: remembers until when the pointer stays visible on a dimmed Monitor 1 (2 s after the last movement)
CursorRevealTick(extend := false) {
    static revealUntil := 0
    if extend {
        revealUntil := A_TickCount + 2000
    }
    return revealUntil
}

; Hides classic Windows tooltip windows (posted, never blocks on the other program)
HideTooltipWindows() {
    try {
        for hwnd in WinGetList("ahk_class tooltips_class32") {
            DllCall("ShowWindowAsync", "Ptr", hwnd, "Int", 0)
        }
    }
}

UpdateCursorVisibility() {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isTestingPrimaryDim, isCursorIdleHidden, areCursorsHidden, lastDisplayChangeTick
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet
    static busy := false
    static rcL := 0, rcT := 0, rcR := 0, rcB := 0, priIdx := 1, rcTick := 0, rcStamp := -1
    static arrowApplied := false, arrowMarkH := 0, tipTick := 0
    if busy {
        return    ; [hide-fix-4] another timer interrupted a half-finished hide / restore: let the first call finish
    }
    busy := true
    try {
        shouldHide := isCursorIdleHidden
        arrowOnly := false
        primaryDimActive := isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed || isTestingPrimaryDim
        extraDimActive := isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0
        if (primaryDimActive || extraDimActive) {
            now := A_TickCount
            ; Monitor 1 geometry is cached (refreshed every 2 s and after any display change)
            if (rcStamp != lastDisplayChangeTick || (now - rcTick) > 2000) {
                rcStamp := lastDisplayChangeTick
                rcTick := now
                try {
                    priIdx := MonitorGetPrimary()
                    MonitorGet(priIdx, &rcL, &rcT, &rcR, &rcB)
                }
            }
            pt := Buffer(8, 0)
            if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
                x := NumGet(pt, 0, "Int")
                y := NumGet(pt, 4, "Int")
                            onDimmed := false
                onPrimaryScreen := false
                clickMode := false
                gameRun := IsCompGameRunning()
                if (x >= rcL && x < rcR && y >= rcT && y < rcB) {
                    if (primaryDimActive && (!gameRun || isManualBlackoutOn || isManualPrimaryDimOn || isTestingPrimaryDim || IsCompGameOnMonitor(priIdx))) {
                        onDimmed := true
                        onPrimaryScreen := true
                        clickMode := (GetWakeMode(priIdx) = 2)
                    }
                } else if extraDimActive {
                    mon := GetExtraMonitorAtPoint(x, y)
                                       if (mon >= 2 && (isManualExtraDimOn || manualExtraMonSet.Has(mon) || (isAutoExtraDimmed && extraMonDimmedSet.Has(mon)))
                        && (!gameRun || isManualExtraDimOn || manualExtraMonSet.Has(mon) || IsCompGameOnMonitor(mon))) {
                        onDimmed := true
                        clickMode := (GetWakeMode(mon) = 2)
                    }
                }
                if onDimmed {
                    ; Tooltips of the windows under the overlay must not show on top of it
                    if ((now - tipTick) >= 80) {
                        tipTick := now
                        HideTooltipWindows()
                    }
                    if clickMode {
                        ; Click-only wake: a plain arrow is visible while moving and for 2 s after the last movement, then hidden
                        if (now <= CursorRevealTick()) {
                            shouldHide := false
                            arrowOnly := true
                        } else {
                            shouldHide := true
                        }
                    } else if onPrimaryScreen {
                        shouldHide := true
                    }
                }
            }
        }

        if shouldHide {
            if !areCursorsHidden {
                HideSystemCursors()
            }
            arrowApplied := false
        } else if arrowOnly {
            if areCursorsHidden {
                RestoreSystemCursors()
                arrowApplied := false
            }
            ; Every pointer shape becomes the normal arrow (no resize / hand / text cursors over the black screen)
            if (!arrowApplied || DllCall("LoadCursor", "Ptr", 0, "Ptr", 32513, "Ptr") != arrowMarkH) {
                arrow := DllCall("LoadCursor", "Ptr", 0, "Ptr", 32512, "Ptr")
                if arrow {
                    for id in BlankCursorIds() {
                        if (id = 32512) {
                            continue
                        }
                        hCopy := DllCall("CopyImage", "Ptr", arrow, "UInt", 2, "Int", 0, "Int", 0, "UInt", 0, "Ptr")
                        if (hCopy && !DllCall("SetSystemCursor", "Ptr", hCopy, "UInt", id, "Int")) {
                            DllCall("DestroyCursor", "Ptr", hCopy)
                        }
                    }
                    arrowMarkH := DllCall("LoadCursor", "Ptr", 0, "Ptr", 32513, "Ptr")
                    arrowApplied := true
                }
            }
        } else {
            if areCursorsHidden {
                RestoreSystemCursors()
                arrowApplied := false
            } else if arrowApplied {
                arrowApplied := false
                if (DllCall("LoadCursor", "Ptr", 0, "Ptr", 32513, "Ptr") = arrowMarkH) {
                    RestoreSystemCursors()    ; give the normal cursors back
                }
            }
        }
    } finally {
        busy := false
    }
}BlankCursorIds() {
    static ids := [32512, 32513, 32514, 32515, 32516, 32642, 32643, 32644, 32645, 32646, 32648, 32649, 32650, 32651, 32652, 32653]
    return ids
}

; Separate hidden process that restores the cursors the moment this app exits for ANY reason (crash, Task Manager kill)
; Separate hidden process that, when this app exits for ANY reason (crash, Task Manager kill), restores the cursors and the desktop icons
StartCursorWatchdog() {
    static started := false
    if started
        return
    started := true
    code := "
    (
param([int]$p)
Wait-Process -Id $p -ErrorAction SilentlyContinue
Add-Type -Namespace W -Name U -MemberDefinition '
[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, IntPtr c, uint d);
[DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string t);
[DllImport("user32.dll")] public static extern IntPtr FindWindowEx(IntPtr p, IntPtr a, string c, string t);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
[DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr h, uint k, byte a, uint f);
'
[W.U]::SystemParametersInfo(0x57, 0, [IntPtr]::Zero, 0) | Out-Null
$z = [IntPtr]::Zero
$dv = [W.U]::FindWindowEx([W.U]::FindWindow('Progman', $null), $z, 'SHELLDLL_DefView', $null)
$w = $z
while ($dv -eq $z) {
  $w = [W.U]::FindWindowEx($z, $w, 'WorkerW', $null)
  if ($w -eq $z) { break }
  $dv = [W.U]::FindWindowEx($w, $z, 'SHELLDLL_DefView', $null)
}
if ($dv -ne $z) {
  $lv = [W.U]::FindWindowEx($dv, $z, 'SysListView32', $null)
  if ($lv -ne $z) {
    [W.U]::SetLayeredWindowAttributes($lv, 0, 255, 3) | Out-Null
    [W.U]::ShowWindow($lv, 8) | Out-Null
  }
}
    )"
    ps1 := A_Temp "\OLEDEngine_Restore.ps1"
    try FileDelete(ps1)
    FileAppend(code, ps1, "UTF-8")
    Run('powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' ps1 '" ' DllCall("GetCurrentProcessId"), , "Hide")
}
HideSystemCursors(force := false) {
    global areCursorsHidden, blankCursorHandles
    Critical    ; [hide-fix-5] the guard timer must not interrupt a half-finished hide
    Critical
    try StartCursorWatchdog()
    if (areCursorsHidden && !force) {
        return
    }
    andMask := Buffer(128, 0xFF)
    xorMask := Buffer(128, 0x00)
    handles := Map()
    for id in BlankCursorIds() {
        hBlank := DllCall("CreateCursor", "Ptr", 0, "Int", 0, "Int", 0, "Int", 32, "Int", 32, "Ptr", andMask.Ptr, "Ptr", xorMask.Ptr, "Ptr")
        if !hBlank {
            continue
        }
        if DllCall("SetSystemCursor", "Ptr", hBlank, "UInt", id, "Int") {
            handles[id] := DllCall("LoadCursor", "Ptr", 0, "Ptr", id, "Ptr")    ; [hide-fix-5] track EVERY blanked cursor
        } else {
            DllCall("DestroyCursor", "Ptr", hBlank)    ; id not supported on this Windows: do not leak the handle
        }
    }
    blankCursorHandles := handles
    areCursorsHidden := true
    SetTimer(CursorHideGuard, 100)    ; [hide-fix-5] was 250
}
; True while the given system cursor is still our blank one (a monochrome cursor with an all-transparent mask)
IsSystemCursorBlank(id) {
    hCur := DllCall("LoadCursor", "Ptr", 0, "Ptr", id, "Ptr")
    if !hCur {
        return true    ; cannot tell: do not fight it
    }
    maskOff := (A_PtrSize = 8) ? 16 : 12
    ii := Buffer((A_PtrSize = 8) ? 32 : 20, 0)
    if !DllCall("GetIconInfo", "Ptr", hCur, "Ptr", ii.Ptr, "Int") {
        return true
    }
    hMask  := NumGet(ii, maskOff, "Ptr")
    hColor := NumGet(ii, maskOff + A_PtrSize, "Ptr")
    blank := false
    if (hColor = 0 && hMask) {
        bm := Buffer(32, 0)
        if DllCall("GetObjectW", "Ptr", hMask, "Int", (A_PtrSize = 8) ? 32 : 24, "Ptr", bm.Ptr, "Int") {
            wBytes := NumGet(bm, 12, "Int")
            h      := NumGet(bm, 8, "Int")
            total  := wBytes * h
            half   := total // 2
            if (half > 0) {
                buf := Buffer(total, 0)
                if (DllCall("GetBitmapBits", "Ptr", hMask, "Int", total, "Ptr", buf.Ptr, "Int") > 0) {
                    blank := (NumGet(buf, 0, "UChar") = 0xFF && NumGet(buf, half, "UChar") = 0x00)
                }
            }
        }
    }
    if hMask {
        DllCall("DeleteObject", "Ptr", hMask)
    }
    if hColor {
        DllCall("DeleteObject", "Ptr", hColor)
    }
    return blank
}

; Windows, a theme change, the eyedropper or another program can quietly put the normal cursors back.
; While the cursor should be hidden this checks (cheaply) that the blank ones are still in place and re-applies them ONLY if they are not,
; so there is no constant re-applying that could itself flicker.
CursorHideGuard() {
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
        global areCursorsHidden, blankCursorHandles, eyedropperCursorActive, cursorGuardReapplyCount
    global isCursorIdleHidden, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isTestingPrimaryDim
    static recent := []
    Critical
    if !areCursorsHidden {
        SetTimer(CursorHideGuard, 0)
        recent := []
        return
    }
    ; Failsafe: cursors are blank but nothing wants them hidden -> give them back
    if (!isCursorIdleHidden && !isManualBlackoutOn && !isManualPrimaryDimOn && !isAutoPrimaryDimmed && !isTestingPrimaryDim) {
        RestoreSystemCursors()
        return
    }
    if eyedropperCursorActive {
        return
    }
    ; [hide-fix-5] checks every cursor we blanked, not just 3
    intact := true
    for id, h in blankCursorHandles {
        if (DllCall("LoadCursor", "Ptr", 0, "Ptr", id, "Ptr") != h && !IsSystemCursorBlank(id)) {
            intact := false
            break
        }
    }
    if intact {
        return
    }
    ; [hide-fix-5] Loop protection only: if we already re-applied 8 times in 5 s, allow 1 per second.
    ; (The old 10 s back-off left the cursor visible for 10 s.)
    now := A_TickCount
    while (recent.Length && (now - recent[1]) > 5000) {
        recent.RemoveAt(1)
    }
    if (recent.Length >= 8 && (now - recent[recent.Length]) < 1000) {
        return
    }
    recent.Push(now)
    cursorGuardReapplyCount += 1
    DebugLogEvent("Cursor guard: blank cursors were replaced by something else - hiding them again (" recent.Length " in last 5 s)")
    HideSystemCursors(true)
}

; [hide-fix-5] Another program called SPI_SETCURSORS (or the theme changed): re-blank right away instead of waiting for a poll
OnSettingChangeMsg(wParam, lParam, msg, hwnd) {
    global areCursorsHidden
    if !areCursorsHidden {
        return
    }
    if (msg = 0x001A && wParam != 0x57) {    ; WM_SETTINGCHANGE: only SPI_SETCURSORS matters
        return
    }
    SetTimer(ReblankCursorsSoon, -10)
}

ReblankCursorsSoon() {
    CursorHideGuard()
}

RestoreSystemCursors() {
    global areCursorsHidden
    SetTimer(CursorHideGuard, 0)
    DllCall("SystemParametersInfo", "UInt", 0x0057, "UInt", 0, "Ptr", 0, "UInt", 0)
    areCursorsHidden := false
}
