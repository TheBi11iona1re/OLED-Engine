; ==============================================================================
; Hotkeys.ahk  -  Per-monitor hotkeys and the utility hotkeys (restore cursor / diagnostics / dev reload)
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (11):
;   GetMonitorHotkeyVar, SetMonitorHotkeyVar, GetUtilityHotkeyVar, SetUtilityHotkeyVar,
;   FormatHotkeyForDisplay, UnregisterAllMonitorHotkeys, RegisterAllMonitorHotkeys,
;   MakeMonitorHotkeyCallback, HandleMonitorHotkeyAction, NormalizeUtilityHotkey, RegisterUtilityHotkeys
;
; NOTE: this file ends with two start-up lines (RegisteredUtilityHotkeys := [] and RegisterUtilityHotkeys()).
;       Keep it the LAST include in OLED_Engine.ahk so they run after the start-up block, as before.
; ==============================================================================

GetMonitorHotkeyVar(monIdx) {
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    switch monIdx {
        case 1: return Mon1_Hotkey
        case 2: return Mon2_Hotkey
        case 3: return Mon3_Hotkey
        case 4: return Mon4_Hotkey
        case 5: return Mon5_Hotkey
        default: return ""
    }
}

SetMonitorHotkeyVar(monIdx, hkStr) {
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    cleanHk := Trim(hkStr)
    switch monIdx {
        case 1: Mon1_Hotkey := cleanHk
        case 2: Mon2_Hotkey := cleanHk
        case 3: Mon3_Hotkey := cleanHk
        case 4: Mon4_Hotkey := cleanHk
        case 5: Mon5_Hotkey := cleanHk
    }
}

GetUtilityHotkeyVar(key) {
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey
    switch key {
        case "CursorRestore": return Util_CursorRestore_Hotkey
        case "Diagnostics":   return Util_Diagnostics_Hotkey
        case "DevReload":     return Util_DevReload_Hotkey
    }
    return ""
}

SetUtilityHotkeyVar(key, hk) {
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey
    hk := Trim(hk)
    switch key {
        case "CursorRestore": Util_CursorRestore_Hotkey := hk
        case "Diagnostics":   Util_Diagnostics_Hotkey := hk
        case "DevReload":     Util_DevReload_Hotkey := hk
    }
}

FormatHotkeyForDisplay(hkStr) {
    if (hkStr = "") {
        return ""
    }
    s := hkStr
    s := StrReplace(s, "^", "Ctrl+")
    s := StrReplace(s, "!", "Alt+")
    s := StrReplace(s, "+", "Shift+")
    s := StrReplace(s, "#", "Win+")
    return s
}

UnregisterAllMonitorHotkeys() {
    global RegisteredHotkeysList
    for item in RegisteredHotkeysList {
        try Hotkey(item.hk, item.fn, "Off")
    }
    RegisteredHotkeysList := []
}

RegisterAllMonitorHotkeys() {
    global RegisteredHotkeysList, MAX_MONITORS
    UnregisterAllMonitorHotkeys()

    monCount := GetDetectedMonitorCount()
    Loop Min(MAX_MONITORS, monCount) {
        idx := A_Index
        hkStr := Trim(GetMonitorHotkeyVar(idx))
        if (hkStr != "") {
            fn := MakeMonitorHotkeyCallback(idx)
            try {
                Hotkey(hkStr, fn, "On")
                RegisteredHotkeysList.Push({ hk: hkStr, fn: fn })
            }
        }
    }
}

MakeMonitorHotkeyCallback(monIdx) {
    return (*) => HandleMonitorHotkeyAction(monIdx)
}

HandleMonitorHotkeyAction(monIdx) {
    global lastMonitorHotkeyTick
    if (monIdx > GetDetectedMonitorCount()) {
        return
    }
    lastMonitorHotkeyTick := A_TickCount    ; the keystrokes of this hotkey are not "activity" for the other monitors
    priIdx := MonitorGetPrimary()
    if (monIdx = priIdx) {
        TogglePrimaryDimOrBlackout()
    } else {
        ToggleSpecificExtraMonitor(monIdx)
    }
}

RegisteredUtilityHotkeys := []

NormalizeUtilityHotkey(hk) {
    ; The Hotkey control cannot record left/right keys. Force Ctrl+Alt combos to the LEFT keys so AltGr never triggers them.
    if (InStr(hk, "^") && InStr(hk, "!")) {
        hk := RegExReplace(RegExReplace(hk, "(?<![<>])\^", "<^"), "(?<![<>])!", "<!")
    }
    return hk
}

RegisterUtilityHotkeys() {
    global RegisteredUtilityHotkeys
    for item in RegisteredUtilityHotkeys {
        try Hotkey(item.hk, item.fn, "Off")
    }
    RegisteredUtilityHotkeys := []
    list := [
        { key: "CursorRestore", def: "<^<!c", fn: (*) => (SetCursorIdleHidden(false), RestoreSystemCursors()) },
        { key: "Diagnostics",   def: "<^<!h", fn: (*) => ShowHideDiagnostics() },
        { key: "DevReload",     def: "<^<!r", fn: (*) => (DebugLogEvent("Dev reload hotkey triggered"), Reload()) }
    ]
    for item in list {
        hk := NormalizeUtilityHotkey(Trim(GetUtilityHotkeyVar(item.key)))
        if (hk = "") {
            hk := item.def
        }
        ok := false
        try {
            Hotkey(hk, item.fn, "On")
            ok := true
        }
        if (!ok) {
            hk := item.def
            try Hotkey(hk, item.fn, "On")
        }
        RegisteredUtilityHotkeys.Push({ hk: hk, fn: item.fn })
    }
}
RegisterUtilityHotkeys()
