; ==============================================================================
; LongIdle.ahk  -  Long-idle display off: picks monitors, DDC power off, wake watch
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (7):
;   CheckLongIdle, LongIdleSelectedMonitors, LongIdleSpecFromList, LongIdleDdcPower, LongIdleTurnOff,
;   LongIdleWakeWatch, LongIdleWakeAll
; ==============================================================================

CheckLongIdle() {
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global LongIdle_Off_Enabled, LongIdle_Off_Min, isSessionLocked, isAutomationPaused, lastCursorInputTick
    static sent := false
    if (!LongIdle_Off_Enabled || isSessionLocked || isAutomationPaused) {
        sent := false
        return
    }
    idleMs := Min(A_TimeIdle, A_TickCount - lastCursorInputTick)
    if (idleMs < Max(1, LongIdle_Off_Min) * 60000) {
        sent := false
        return
    }
    if sent {
        return
    }
   if (PresetNeverDimActive() || IsExcludedProcessRunning() || IsCompGameRunning() || GetMoviePlayingMonitorsCached().Count > 0) {
        return
    }
    sent := true
    LongIdleTurnOff()
}

; ------------------------------------------------------------------------------
; LONG-IDLE DISPLAY OFF - which monitors, and how they are switched off
;   All monitors    -> Windows' own display-off signal (Windows wakes them on the first key or mouse move)
;   Some monitors   -> a DDC/CI "power off" sent to just those monitors; they are switched back on as soon as input arrives
; Nothing here runs while the feature is off, and the wake watcher only exists while a monitor is switched off.
; ------------------------------------------------------------------------------
LongIdleSelectedMonitors() {
    global LongIdle_Off_Monitors
    count := GetDetectedMonitorCount()
    out := []
    spec := StrLower(Trim(LongIdle_Off_Monitors))
    if (spec = "" || spec = "all") {
        Loop count {
            out.Push(A_Index)
        }
        return out
    }
    seen := Map()
    for part in StrSplit(spec, [",", ";", " "], " `t") {
        if (IsInteger(part) && part >= 1 && part <= count && !seen.Has(Integer(part))) {
            seen[Integer(part)] := true
            out.Push(Integer(part))
        }
    }
    return out
}

LongIdleSpecFromList(list, count) {
    if (list.Length >= count) {
        return "all"
    }
    spec := ""
    for m in list {
        spec .= (spec = "" ? "" : ",") m
    }
    return (spec = "") ? "all" : spec
}

; Sends the DDC/CI power command (VCP code 0xD6: 1 = on, 4 = off) to one monitor. True if the monitor accepted it.
LongIdleDdcPower(monIdx, turnOn) {
    ok := false
    try {
        MonitorGet(monIdx, &l, &t, &r, &b)
        cx := (l + r) // 2
        cy := (t + b) // 2
        hMon := DllCall("user32\MonitorFromPoint", "Int64", (cx & 0xFFFFFFFF) | (cy << 32), "UInt", 2, "Ptr")
        if !hMon {
            return false
        }
        cnt := 0
        if (!DllCall("dxva2\GetNumberOfPhysicalMonitorsFromHMONITOR", "Ptr", hMon, "UInt*", &cnt, "Int") || cnt < 1) {
            return false
        }
        stride := A_PtrSize + 256            ; PHYSICAL_MONITOR is packed: handle + 128 wide chars
        pm := Buffer(cnt * stride, 0)
        if !DllCall("dxva2\GetPhysicalMonitorsFromHMONITOR", "Ptr", hMon, "UInt", cnt, "Ptr", pm, "Int") {
            return false
        }
        Loop cnt {
            hPhys := NumGet(pm, (A_Index - 1) * stride, "Ptr")
            if (hPhys && DllCall("dxva2\SetVCPFeature", "Ptr", hPhys, "UChar", 0xD6, "UInt", turnOn ? 1 : 4, "Int")) {
                ok := true
            }
        }
        DllCall("dxva2\DestroyPhysicalMonitors", "UInt", cnt, "Ptr", pm)
    }
    return ok
}

LongIdleTurnOff(list := "") {
    global longIdleDdcOff, longIdleOffTick
    static warned := false
    if !IsObject(list) {
        list := LongIdleSelectedMonitors()
    }
    if (list.Length = 0) {
        return
    }
    if (list.Length >= GetDetectedMonitorCount()) {
        DebugLogEvent("Long idle - sending the display-off signal (all monitors)")
        try PostMessage(0x0112, 0xF170, 2, , "Program Manager")    ; WM_SYSCOMMAND, SC_MONITORPOWER, off
        return
    }
    longIdleOffTick := A_TickCount
    done := ""
    failed := ""
    for m in list {
        if LongIdleDdcPower(m, false) {
            longIdleDdcOff[m] := 0
            done .= (done = "" ? "" : ", ") m
        } else {
            failed .= (failed = "" ? "" : ", ") m
        }
    }
    if (done != "") {
        DebugLogEvent("Long idle - switched off monitor(s) " done " through DDC/CI")
    }
    if (failed != "") {
        DebugLogEvent("Long idle - monitor(s) " failed " did not accept the DDC/CI power command")
        if !warned {
            warned := true
            try TrayTip("Monitor " failed " did not accept the power-off command. Turn DDC/CI on in the monitor's own menu, or choose All monitors under OLED Care.", "OLED Engine", 2)
        }
    }
    if (longIdleDdcOff.Count > 0) {
        SetTimer(LongIdleWakeWatch, 250)
    }
}

; Runs only while a monitor is switched off: the first input after that moment switches everything back on
LongIdleWakeWatch() {
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global longIdleDdcOff, longIdleOffTick, lastCursorInputTick
    if (longIdleDdcOff.Count = 0) {
        SetTimer(LongIdleWakeWatch, 0)
        return
    }
    retry := false
    for m, fails in longIdleDdcOff {
        if (fails > 0) {
            retry := true
            break
        }
    }
    elapsedSinceOff := A_TickCount - longIdleOffTick
    if (!retry && elapsedSinceOff < 1500) {
        return
    }
    userInputAfterSettle := (lastCursorInputTick > longIdleOffTick + 1500) || (A_TimeIdle < elapsedSinceOff - 1500)
    if (retry || userInputAfterSettle) {
        LongIdleWakeAll()
    }
}
LongIdleWakeAll() {
    global longIdleDdcOff
    if (longIdleDdcOff.Count = 0) {
        return
    }
    keys := []
    for m in longIdleDdcOff {
        keys.Push(m)
    }
    for m in keys {
        if LongIdleDdcPower(m, true) {
            longIdleDdcOff.Delete(m)
        } else {
            fails := longIdleDdcOff[m] + 1
            if (fails >= 8) {
                DebugLogEvent("Long idle - monitor " m " did not answer the wake command; giving up (use its power button if it stays dark)")
                longIdleDdcOff.Delete(m)
            } else {
                longIdleDdcOff[m] := fails
            }
        }
    }
    if (longIdleDdcOff.Count = 0) {
        SetTimer(LongIdleWakeWatch, 0)
    }
}
