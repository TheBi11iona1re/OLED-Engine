; ==============================================================================
; AppLifecycle.ahk  -  Start-with-Windows registry entry, session lock / unlock hook, clean-up on exit
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (7):
;   RegisterSessionLockHook, UnregisterSessionLockHook, OnSessionChangeMsg, HasStartupArg,
;   SyncStartupRegistry, IsStartupRegistryEnabled, CleanupOnExit
; ==============================================================================

RegisterSessionLockHook() {
    try DllCall("wtsapi32\WTSRegisterSessionNotification", "Ptr", A_ScriptHwnd, "UInt", 0)
}

UnregisterSessionLockHook() {
    try DllCall("wtsapi32\WTSUnRegisterSessionNotification", "Ptr", A_ScriptHwnd)
}

OnSessionChangeMsg(wParam, lParam, msg, hwnd) {
    global isSessionLocked, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet, extraMonPreDimSet, primaryPreDimAlpha, lastOledCareTick

    if (wParam = 0x7) {
        ; WTS_SESSION_LOCK
        isSessionLocked := true
        DebugLogEvent("Windows locked - overlays removed, cursor and desktop icons restored")
        if isManualBlackoutOn {
            SetManualBlackout(false)
        }
        isManualPrimaryDimOn := false
        isAutoPrimaryDimmed  := false
        primaryPreDimAlpha   := 0
        isManualExtraDimOn   := false
        isAutoExtraDimmed    := false
        manualExtraMonSet    := Map()
        extraMonDimmedSet    := Map()
        extraMonPreDimSet    := Map()
        SetCursorIdleHidden(false)
        RestoreDesktopIconsImmediate()
        UpdateCursorVisibility()
        StartPrimaryOverlayFade(0, 0)
        StartExtraFade(0, 0)
    } else if (wParam = 0x8) {
        ; WTS_SESSION_UNLOCK
        isSessionLocked := false
        lastOledCareTick := A_TickCount
        ResetAllIdleTimers()
        RestoreSystemCursors()
        DebugLogEvent("Windows unlocked - idle timers restarted")
    }
}

HasStartupArg() {
    for arg in A_Args {
        clean := StrLower(Trim(arg, ' "`t'))
        if (clean = "/startup" || clean = "-startup") {
            return true
        }
    }
    return false
}

SyncStartupRegistry(enable) {
    global StartupRegKey, StartupRegValueName
    try {
        try RegDelete(StartupRegKey, "DisplayDimmerBlackout")
        if enable {
            cmd := A_IsCompiled
                ? ('"' A_ScriptFullPath '" /startup')
                : ('"' A_AhkPath '" "' A_ScriptFullPath '" /startup')
            RegWrite(cmd, "REG_SZ", StartupRegKey, StartupRegValueName)
        } else {
            try RegDelete(StartupRegKey, StartupRegValueName)
        }
    }
}
IsStartupRegistryEnabled() {
    global StartupRegKey, StartupRegValueName
    try {
        val := RegRead(StartupRegKey, StartupRegValueName)
        return (val != "")
    }
    return false
}

CleanupOnExit(exitReason, exitCode) {
    if (IsSet(IsGameModeActive) && IsGameModeActive && exitReason != "Logoff" && exitReason != "Shutdown") {
        try ExitGameMode(false)
    }
    global hMinimalMonitorIcon, hActiveTrayIcon, hMenuAlertIcon
    global themeBgBrush, themeSurfaceBrush
    try StopWakeMouseHook()
    try LongIdleWakeAll()
    DebugLogEvent("OLED Engine stopped (" exitReason ")")
    for fn in [
        (*) => StopDesktopIconWinEventHook(),
        (*) => RestoreWindowsTaskbarAutoHideOnExit(),
        (*) => TaskbarDimming.Shutdown(),
        (*) => UnregisterSessionLockHook(),
        (*) => UnregisterAllMonitorHotkeys(),
        (*) => SaveOledCareState(),
        (*) => RestoreDesktopIconsImmediate(),
        (*) => RestoreSystemCursors()
    ] {
        try fn.Call()
        catch as err {
            try DebugLogEvent("CleanupOnExit error: " err.Message " (" err.File ":" err.Line ")", "ERROR")
        }
    }
    if (hActiveTrayIcon && hActiveTrayIcon != hMinimalMonitorIcon) {
        try DllCall("DestroyIcon", "Ptr", hActiveTrayIcon)
    }
    if hMenuAlertIcon {
        try DllCall("DestroyIcon", "Ptr", hMenuAlertIcon)
    }
    if hMinimalMonitorIcon {
        try DllCall("DestroyIcon", "Ptr", hMinimalMonitorIcon)
    }
    for br in [themeBgBrush, themeSurfaceBrush] {
        if br {
            try DllCall("DeleteObject", "Ptr", br)
        }
    }
}
