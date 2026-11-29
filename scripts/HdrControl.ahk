; ==============================================================================
; HdrControl.ahk  -  Reading and switching the Windows HDR state of each monitor
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (6):
;   IsAnyExtraDisplayHdrEnabled, GetMonitorHdrInfo, QueryWindowsPrimaryHdrState, SetMonitorHdrState,
;   SetWindowsPrimaryHdrState, IsPrimaryDisplayHdrEnabled
; ==============================================================================

IsAnyExtraDisplayHdrEnabled() {
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx && GetMonitorHdrInfo(A_Index).enabled) {
            return true
        }
    }
    return false
}

IsWin11_24H2OrNewer() {
    static isNew := ""
    if (isNew = "") {
        parts := StrSplit(A_OSVersion, ".")
        isNew := (parts.Length >= 3 && IsInteger(parts[3]) && Integer(parts[3]) >= 26100) ? 1 : 0
    }
    return !!isNew
}

GetMonitorHdrInfo(monIdx) {
    monName := ""
    try monName := MonitorGetName(monIdx)
    if (monName = "") {
        return { supported: false, enabled: false }
    }

    topo := GetDisplayTopoSnapshot()
    if !topo.paths.Has(monName) {
        return { supported: false, enabled: false }
    }
    tgt := topo.paths[monName]

    ; Windows 11 24H2+ (build 26100+): GET_ADVANCED_COLOR_INFO_2 (type 15) distinguishes HDR from WCG/ACM
    if IsWin11_24H2OrNewer() {
        colorBuf2 := Buffer(36, 0)
        NumPut("UInt", 15, colorBuf2, 0)
        NumPut("UInt", 36, colorBuf2, 4)
        NumPut("UInt", tgt.tgtLow, colorBuf2, 8)
        NumPut("Int", tgt.tgtHigh, colorBuf2, 12)
        NumPut("UInt", tgt.tgtId, colorBuf2, 16)

        if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", colorBuf2.Ptr, "Int") = 0) {
            flags2       := NumGet(colorBuf2, 20, "UInt")
            activeMode   := NumGet(colorBuf2, 32, "UInt") ; 0=SDR, 1=WCG, 2=HDR
            hdrSupported := (flags2 & 0x10) != 0
            hdrEnabled   := hdrSupported && (((flags2 & 0x20) != 0) || activeMode = 2)
            return { supported: hdrSupported, enabled: hdrEnabled }
        }
    }

    colorBuf    := Buffer(32, 0)
    sdrWhiteBuf := Buffer(24, 0)

    DllCall("RtlZeroMemory", "Ptr", colorBuf.Ptr, "UPtr", 32)
    NumPut("UInt", 9, colorBuf, 0)
    NumPut("UInt", 32, colorBuf, 4)
    NumPut("UInt", tgt.tgtLow, colorBuf, 8)
    NumPut("Int", tgt.tgtHigh, colorBuf, 12)
    NumPut("UInt", tgt.tgtId, colorBuf, 16)

    if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", colorBuf.Ptr, "Int") = 0) {
        flags         := NumGet(colorBuf, 20, "UInt")
        encoding      := NumGet(colorBuf, 24, "UInt")
        bpc           := NumGet(colorBuf, 28, "UInt")
        advSupported  := (flags & 0x1) != 0
        advEnabled    := (flags & 0x2) != 0
        forceDisabled := (flags & 0x4) != 0

        DllCall("RtlZeroMemory", "Ptr", sdrWhiteBuf.Ptr, "UPtr", 24)
        NumPut("UInt", 11, sdrWhiteBuf, 0)
        NumPut("UInt", 24, sdrWhiteBuf, 4)
        NumPut("UInt", tgt.tgtLow, sdrWhiteBuf, 8)
        NumPut("Int", tgt.tgtHigh, sdrWhiteBuf, 12)
        NumPut("UInt", tgt.tgtId, sdrWhiteBuf, 16)
        hasSdrWhiteLevel := (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", sdrWhiteBuf.Ptr, "Int") = 0)
            && (NumGet(sdrWhiteBuf, 20, "UInt") >= 1000)

        supported := advSupported && !forceDisabled && (bpc >= 10 || encoding = 3) && hasSdrWhiteLevel
        enabled   := supported && (advEnabled || encoding = 3)
        return { supported: supported, enabled: enabled }
    }
    return { supported: false, enabled: false }
}

QueryWindowsPrimaryHdrState() {
    return GetMonitorHdrInfo(MonitorGetPrimary()).enabled
}

SetMonitorHdrState(monIdx, enableHdr) {
    global cachedHdrState, Active_HDR_Mode, lastHdrCheckTick, lastDisplayChangeTick
    priIdx := MonitorGetPrimary()
    curInfo := GetMonitorHdrInfo(monIdx)
    if !curInfo.supported {
        return false
    }
    lastDisplayChangeTick := A_TickCount

    targetHdr := !!enableHdr
    applied := false

    monName := ""
    try monName := MonitorGetName(monIdx)
    topo := GetDisplayTopoSnapshot()

    if (monName != "" && topo.paths.Has(monName)) {
        tgt := topo.paths[monName]
        setColorBuf := Buffer(24, 0)
        NumPut("UInt", IsWin11_24H2OrNewer() ? 16 : 10, setColorBuf, 0)
        NumPut("UInt", 24, setColorBuf, 4)
        NumPut("UInt", tgt.tgtLow, setColorBuf, 8)
        NumPut("Int", tgt.tgtHigh, setColorBuf, 12)
        NumPut("UInt", tgt.tgtId, setColorBuf, 16)
        NumPut("UInt", targetHdr ? 0x1 : 0x0, setColorBuf, 20)

        if (DllCall("user32\DisplayConfigSetDeviceInfo", "Ptr", setColorBuf.Ptr, "Int") = 0) {
            applied := true
        } else if IsWin11_24H2OrNewer() {
            NumPut("UInt", 10, setColorBuf, 0)
            if (DllCall("user32\DisplayConfigSetDeviceInfo", "Ptr", setColorBuf.Ptr, "Int") = 0) {
                applied := true
            }
        }
    }

    if (!applied && monIdx = priIdx) {
        Send("{LWin down}{LAlt down}b{LAlt up}{LWin up}")
        Sleep(450)
    }

    InvalidateDisplayTopoCache()
    lastDisplayChangeTick := A_TickCount
    actualHdr := GetMonitorHdrInfo(monIdx).enabled
    if (monIdx = priIdx) {
        cachedHdrState := actualHdr
        Active_HDR_Mode := actualHdr
        lastHdrCheckTick := A_TickCount
    }
    DebugLogEvent("HDR on Monitor " monIdx ": asked for " (targetHdr ? "ON" : "OFF") ", result is " (actualHdr ? "ON" : "OFF") ((actualHdr = targetHdr) ? "" : " - Windows did not apply the change"), (actualHdr = targetHdr) ? "INFO" : "WARN")
    return actualHdr
}

SetWindowsPrimaryHdrState(enableHdr) {
    return SetMonitorHdrState(MonitorGetPrimary(), enableHdr)
}

IsPrimaryDisplayHdrEnabled() {
    global cachedHdrState, lastHdrCheckTick
    if (A_TickCount - lastHdrCheckTick < 30000) {    ; [perf-1] was 5000; display changes refresh it sooner (HandleDisplayOrPowerChange)
        return cachedHdrState
    }
    lastHdrCheckTick := A_TickCount
    cachedHdrState := QueryWindowsPrimaryHdrState()
    return cachedHdrState
}
