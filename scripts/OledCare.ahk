; ==============================================================================
; OledCare.ahk  -  OLED care: active-time stats, saving them, pixel-refresh reminder timing and alerts
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (13):
;   GetOledRefreshStatus, GetRefreshReminderThresholdMs, FormatRefreshIntervalLabel,
;   CheckStartupOledRefreshReminder, DispatchRefreshReminderAlert, LoadOledCareState, SaveOledCareState,
;   FormatDuration, MarkPixelRefreshed, ResetMonitor1Stats, ResetMonitor2PlusStats,
;   ResetAllCareAndStats, TickOledCare
; ==============================================================================

GetOledRefreshStatus() {
    global OLED_Refresh_Reminder_Enabled, oledActiveMsSinceRefresh
    thresholdMs := GetRefreshReminderThresholdMs()
    if (!OLED_Refresh_Reminder_Enabled || thresholdMs <= 0) {
        return { state: 0, pct: 0.0, thresholdMs: thresholdMs, remainingMs: 0, overdueMs: 0 }
    }
    pct := (oledActiveMsSinceRefresh / thresholdMs) * 100.0
    if (oledActiveMsSinceRefresh >= thresholdMs) {
        return { state: 2, pct: pct, thresholdMs: thresholdMs, remainingMs: 0, overdueMs: oledActiveMsSinceRefresh - thresholdMs }
    }
    if (pct >= 85.0) {
        return { state: 1, pct: pct, thresholdMs: thresholdMs, remainingMs: thresholdMs - oledActiveMsSinceRefresh, overdueMs: 0 }
    }
    return { state: 0, pct: pct, thresholdMs: thresholdMs, remainingMs: thresholdMs - oledActiveMsSinceRefresh, overdueMs: 0 }
}
GetRefreshReminderThresholdMs() {
    global OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    totalMins := (Max(0, OLED_Refresh_Reminder_Days) * 1440)
        + (Max(0, OLED_Refresh_Reminder_Hours) * 60)
        + Max(0, Min(59, OLED_Refresh_Reminder_Minutes))
    return totalMins * 60000
}

FormatRefreshIntervalLabel() {
    global OLED_Refresh_Reminder_Days, OLED_Refresh_Reminder_Hours, OLED_Refresh_Reminder_Minutes
    days := Max(0, OLED_Refresh_Reminder_Days)
    hrs  := Max(0, OLED_Refresh_Reminder_Hours)
    mins := Max(0, Min(59, OLED_Refresh_Reminder_Minutes))
    return days "d " hrs "h " mins "m"
}

CheckStartupOledRefreshReminder() {
    global OLED_Refresh_Reminder_Enabled, OLED_Refresh_Alert_Style, oledActiveMsSinceRefresh
    global lastRefreshPromptTick, pendingRefreshReminder, isSessionLocked

    UpdateTrayRefreshVisuals(true)
    if !OLED_Refresh_Reminder_Enabled {
        return
    }
    thresholdMs := GetRefreshReminderThresholdMs()
    if (thresholdMs > 0 && oledActiveMsSinceRefresh >= thresholdMs) {
        if isSessionLocked {
            pendingRefreshReminder := true
            return
        }
        lastRefreshPromptTick := A_TickCount
        pendingRefreshReminder := false
        DebugLogEvent("Pixel refresh is already overdue at startup (active time " FormatDuration(oledActiveMsSinceRefresh) ") - showing the reminder")
        if (OLED_Refresh_Alert_Style = "Notification") {
            try TrayTip("Active time: " FormatDuration(oledActiveMsSinceRefresh) " — run manual OSD pixel refresh.", "Pixel Refresh Reminder", 1)
        } else {
            ShowRefreshReminderPopup()
        }
    }
}

DispatchRefreshReminderAlert() {
    global OLED_Refresh_Alert_Style, oledActiveMsSinceRefresh, pendingRefreshReminder

    if (OLED_Refresh_Alert_Style = "Notification") {
        pendingRefreshReminder := false
        try TrayTip("Active time: " FormatDuration(oledActiveMsSinceRefresh) " — run manual OSD pixel refresh.", "Pixel Refresh Reminder", 1)
        return
    }

    if IsInGameOrFullscreenSession() {
        pendingRefreshReminder := true
        return
    }

    pendingRefreshReminder := false
    ShowRefreshReminderPopup()
}

LoadOledCareState() {
    global CareStateIniPath, oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    try {
        oledActiveMsSinceRefresh     := Integer(IniRead(CareStateIniPath, "Care", "ActiveMsSinceRefresh", "0"))
        primaryDimmedMs              := Integer(IniRead(CareStateIniPath, "Stats", "PrimaryDimmedMs", "0"))
        primaryUndimmedMs            := Integer(IniRead(CareStateIniPath, "Stats", "PrimaryUndimmedMs", "0"))
        secondaryDimmedMs            := Integer(IniRead(CareStateIniPath, "Stats", "SecondaryDimmedMs", "0"))
        secondaryUndimmedMs          := Integer(IniRead(CareStateIniPath, "Stats", "SecondaryUndimmedMs", "0"))
        primaryWakeCount             := Integer(IniRead(CareStateIniPath, "Stats", "PrimaryWakeCount", "0"))
        secondaryWakeCount           := Integer(IniRead(CareStateIniPath, "Stats", "SecondaryWakeCount", "0"))
        primaryDimBlackoutTriggers   := Integer(IniRead(CareStateIniPath, "Stats", "PrimaryDimBlackoutTriggers", "0"))
        secondaryDimBlackoutTriggers := Integer(IniRead(CareStateIniPath, "Stats", "SecondaryDimBlackoutTriggers", "0"))
    }
}

SaveOledCareState() {
    global CareStateIniPath, oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    try {
        IniWrite(oledActiveMsSinceRefresh,     CareStateIniPath, "Care", "ActiveMsSinceRefresh")
        IniWrite(primaryDimmedMs,              CareStateIniPath, "Stats", "PrimaryDimmedMs")
        IniWrite(primaryUndimmedMs,            CareStateIniPath, "Stats", "PrimaryUndimmedMs")
        IniWrite(secondaryDimmedMs,            CareStateIniPath, "Stats", "SecondaryDimmedMs")
        IniWrite(secondaryUndimmedMs,          CareStateIniPath, "Stats", "SecondaryUndimmedMs")
        IniWrite(primaryWakeCount,             CareStateIniPath, "Stats", "PrimaryWakeCount")
        IniWrite(secondaryWakeCount,           CareStateIniPath, "Stats", "SecondaryWakeCount")
        IniWrite(primaryDimBlackoutTriggers,   CareStateIniPath, "Stats", "PrimaryDimBlackoutTriggers")
        IniWrite(secondaryDimBlackoutTriggers, CareStateIniPath, "Stats", "SecondaryDimBlackoutTriggers")
    }
}

FormatDuration(ms, includeSec := true) {
    totalSec := Max(0, Integer(ms // 1000))
    days := totalSec // 86400
    hrs  := Mod(totalSec // 3600, 24)
    mins := Mod(totalSec // 60, 60)
    secs := Mod(totalSec, 60)
    if (days > 0) {
        return includeSec ? (days "d " hrs "h " mins "m " secs "s") : (days "d " hrs "h " mins "m")
    }
    if (hrs > 0) {
        return includeSec ? (hrs "h " mins "m " secs "s") : (hrs "h " mins "m")
    }
    return includeSec ? (mins "m " secs "s") : (mins "m")
}

MarkPixelRefreshed(*) {
    global oledActiveMsSinceRefresh, lastRefreshPromptTick, pendingRefreshReminder
    DebugLogEvent("Pixel refresh marked as done - active-time counter reset (was " FormatDuration(oledActiveMsSinceRefresh) ")")
    oledActiveMsSinceRefresh := 0
    lastRefreshPromptTick    := 0
    pendingRefreshReminder   := false
    CloseRefreshPromptGui()
    SaveOledCareState()
    RefreshStatsGuiFields()
    UpdateTrayRefreshVisuals(true)    ; refreshes tray icon + tray menu (and the Settings alert UI)
    UpdateOledCareAlertUi()           ; clears the ! marker on tab / header / button immediately
    A_IconTip := "OLED Engine — Pixel refresh logged (0m 0s)"
}

ResetMonitor1Stats() {
    global primaryDimmedMs, primaryUndimmedMs, primaryWakeCount, primaryDimBlackoutTriggers
    global oledActiveMsSinceRefresh, lastRefreshPromptTick, pendingRefreshReminder
    primaryDimmedMs            := 0
    primaryUndimmedMs          := 0
    primaryWakeCount           := 0
    primaryDimBlackoutTriggers := 0
    oledActiveMsSinceRefresh   := 0
    lastRefreshPromptTick      := 0
    pendingRefreshReminder     := false
    CloseRefreshPromptGui()
    SaveOledCareState()
    RefreshStatsGuiFields()
    UpdateTrayRefreshVisuals(true)
}

ResetMonitor2PlusStats() {
    global secondaryDimmedMs, secondaryUndimmedMs, secondaryWakeCount, secondaryDimBlackoutTriggers
    secondaryDimmedMs            := 0
    secondaryUndimmedMs          := 0
    secondaryWakeCount           := 0
    secondaryDimBlackoutTriggers := 0
    SaveOledCareState()
    RefreshStatsGuiFields()
}

ResetAllCareAndStats() {
    ResetMonitor1Stats()
    ResetMonitor2PlusStats()
}

TickOledCare() {
    global lastOledCareTick, oledActiveMsSinceRefresh, primaryDimmedMs, primaryUndimmedMs, secondaryDimmedMs, secondaryUndimmedMs
    global primaryWakeCount, secondaryWakeCount, primaryDimBlackoutTriggers, secondaryDimBlackoutTriggers
    global wasPrimaryDimOrBlackoutStat, wasSecondaryDimStat
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, currentPrimaryAlpha
    global isAutoExtraDimmed, isManualExtraDimOn, currentExtraAlpha, manualExtraMonSet
    global OLED_Refresh_Reminder_Enabled, lastRefreshPromptTick, pendingRefreshReminder, isSessionLocked
    static saveTickCounter := 0

    now := A_TickCount
    delta := now - lastOledCareTick
    lastOledCareTick := now

    if (isSessionLocked || delta <= 0 || delta > 10000) {
        return
    }

    isPrimaryDimOrBlackoutNow := isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed || (currentPrimaryAlpha >= 200)
    if (isPrimaryDimOrBlackoutNow && !wasPrimaryDimOrBlackoutStat) {
        primaryDimBlackoutTriggers += 1
    } else if (!isPrimaryDimOrBlackoutNow && wasPrimaryDimOrBlackoutStat) {
        primaryWakeCount += 1
    }
    wasPrimaryDimOrBlackoutStat := isPrimaryDimOrBlackoutNow

    if isPrimaryDimOrBlackoutNow {
        primaryDimmedMs += delta
    } else {
        primaryUndimmedMs += delta
        oledActiveMsSinceRefresh += delta
    }

    if (GetDetectedMonitorCount() > 1) {
        isSecondaryDimNow := isAutoExtraDimmed || isManualExtraDimOn || (manualExtraMonSet.Count > 0) || (currentExtraAlpha >= 100)
        if (isSecondaryDimNow && !wasSecondaryDimStat) {
            secondaryDimBlackoutTriggers += 1
        } else if (!isSecondaryDimNow && wasSecondaryDimStat) {
            secondaryWakeCount += 1
        }
        wasSecondaryDimStat := isSecondaryDimNow

        if isSecondaryDimNow {
            secondaryDimmedMs += delta
        } else {
            secondaryUndimmedMs += delta
        }
    } else {
        wasSecondaryDimStat := false
    }

    saveTickCounter += 1
    if (saveTickCounter >= 300) {    ; [perf-1] every 5 min (was 30 s); CleanupOnExit also saves
        saveTickCounter := 0
        SaveOledCareState()
    }

    UpdateTrayRefreshVisuals(false)

    if OLED_Refresh_Reminder_Enabled {
        thresholdMs := GetRefreshReminderThresholdMs()
        if (thresholdMs > 0 && oledActiveMsSinceRefresh >= thresholdMs && (lastRefreshPromptTick = 0 || now - lastRefreshPromptTick >= 900000)) {
            lastRefreshPromptTick := now
            pendingRefreshReminder := true
            DebugLogEvent("Pixel refresh reminder is due - active time " FormatDuration(oledActiveMsSinceRefresh) " (target " FormatRefreshIntervalLabel() ")")
            SaveOledCareState()
            DispatchRefreshReminderAlert()
        } else if (pendingRefreshReminder && !IsInGameOrFullscreenSession()) {
            DispatchRefreshReminderAlert()
        }
    } else {
        pendingRefreshReminder := false
    }
}
