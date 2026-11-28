; ==============================================================================
; TaskbarAutoHide.ahk  -  Turning the Windows taskbar auto-hide on / off from presets (the taskbar dimmer itself is TaskbarDimming.ahk)
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (4):
;   QueryWindowsTaskbarAutoHide, SetWindowsTaskbarAutoHide, SyncWindowsTaskbarAutoHide,
;   RestoreWindowsTaskbarAutoHideOnExit
; ==============================================================================

QueryWindowsTaskbarAutoHide() {
    static ABM_GETSTATE := 0x00000004, ABS_AUTOHIDE := 0x1
    abd := Buffer(A_PtrSize = 8 ? 48 : 36, 0)
    NumPut("UInt", abd.Size, abd, 0)
    hwndTray := DllCall("FindWindow", "Str", "Shell_TrayWnd", "Ptr", 0, "Ptr")
    if hwndTray {
        NumPut("Ptr", hwndTray, abd, A_PtrSize)
    }
    state := DllCall("shell32\SHAppBarMessage", "UInt", ABM_GETSTATE, "Ptr", abd.Ptr, "UInt")
    return (state & ABS_AUTOHIDE) != 0
}

SetWindowsTaskbarAutoHide(enable) {
    static ABM_SETSTATE := 0x0000000A, ABS_AUTOHIDE := 0x1, ABS_ALWAYSONTOP := 0x2
    abd := Buffer(A_PtrSize = 8 ? 48 : 36, 0)
    NumPut("UInt", abd.Size, abd, 0)
    hwndTray := DllCall("FindWindow", "Str", "Shell_TrayWnd", "Ptr", 0, "Ptr")
    ; Explorer is restarting or not responding: leave the taskbar alone instead of stalling on it
    if (!hwndTray || DllCall("IsHungAppWindow", "Ptr", hwndTray, "Int")) {
        return false
    }
    NumPut("Ptr", hwndTray, abd, A_PtrSize)
    stateVal := enable ? ABS_AUTOHIDE : ABS_ALWAYSONTOP
    NumPut("Ptr", stateVal, abd, A_PtrSize = 8 ? 40 : 28)
    DllCall("shell32\SHAppBarMessage", "UInt", ABM_SETSTATE, "Ptr", abd.Ptr, "UInt")
    ; (The old system-wide "TraySettings" broadcast was removed: it made every window, including a busy Explorer, process a message at once.)
    return true
}

; The taskbar is only touched when the script really needs to: turning auto-hide ON when enabled, and undoing
; only what the script itself changed. With the option off and nothing changed by the script, Explorer is never touched.
SyncWindowsTaskbarAutoHide(enable, captureOriginal := false) {
    global originalTaskbarAutoHide, taskbarChangedByScript
    target := !!enable
    if (!target && originalTaskbarAutoHide = "") {
        return
    }
    cur := QueryWindowsTaskbarAutoHide()
    if (target && originalTaskbarAutoHide = "") {
        originalTaskbarAutoHide := cur
    }
    if (target && !cur) {
        if SetWindowsTaskbarAutoHide(true) {
            taskbarChangedByScript := true
            DebugLogEvent("Windows taskbar auto-hide set to ON")
        }
    } else if (!target && cur && taskbarChangedByScript) {
        if SetWindowsTaskbarAutoHide(false) {
            taskbarChangedByScript := false
            DebugLogEvent("Windows taskbar auto-hide set to OFF")
        }
    }
}

RestoreWindowsTaskbarAutoHideOnExit() {
    global originalTaskbarAutoHide, taskbarChangedByScript
    if (taskbarChangedByScript && originalTaskbarAutoHide != "") {
        cur := QueryWindowsTaskbarAutoHide()
        if (cur != !!originalTaskbarAutoHide) {
            SetWindowsTaskbarAutoHide(!!originalTaskbarAutoHide)
        }
    }
}
