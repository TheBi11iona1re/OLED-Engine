; ==============================================================================
; Monitors.ahk  -  Monitor count / topology cache, friendly names, refresh rate, point-on-monitor tests, display & power change handling
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (11):
;   GetDetectedMonitorCount, InvalidateDisplayTopoCache, GetDisplayTopoSnapshot, GetFriendlyMonitorName,
;   GetMonitorRefreshRate, GetMonitorHoverInfo, GetExtraMonitorAtPoint, IsPointOnPrimaryMonitor,
;   IsPointOnExtraMonitor, OnDisplayOrPowerChange, HandleDisplayOrPowerChange
; ==============================================================================

GetDetectedMonitorCount() {
    global MAX_MONITORS
    return Max(1, Min(MAX_MONITORS, MonitorGetCount()))
}

InvalidateDisplayTopoCache() {
    global cachedDisplayTopo, lastDisplayTopoTick, lastHdrCheckTick
    cachedDisplayTopo := ""
    lastDisplayTopoTick := 0
    lastHdrCheckTick := 0
}

GetDisplayTopoSnapshot() {
    global cachedDisplayTopo, lastDisplayTopoTick
    if (IsObject(cachedDisplayTopo) && (A_TickCount - lastDisplayTopoTick < 1500)) {
        return cachedDisplayTopo
    }

    friendlyByGdi := Map()
    pathByGdi     := Map()

    numPaths := 0
    numModes := 0
    if (DllCall("user32\GetDisplayConfigBufferSizes", "UInt", 2, "UInt*", &numPaths, "UInt*", &numModes, "Int") = 0 && numPaths > 0) {
        pathsBuf := Buffer(numPaths * 72, 0)
        modesBuf := Buffer(numModes * 64, 0)
        if (DllCall("user32\QueryDisplayConfig", "UInt", 2, "UInt*", &numPaths, "Ptr", pathsBuf.Ptr, "UInt*", &numModes, "Ptr", modesBuf.Ptr, "Ptr", 0, "Int") = 0) {
            srcNameBuf := Buffer(84, 0)
            tgtNameBuf := Buffer(420, 0)

            Loop numPaths {
                offset := (A_Index - 1) * 72
                pathFlags := NumGet(pathsBuf, offset + 68, "UInt")
                if !(pathFlags & 0x1) {
                    continue
                }
                srcAdapterLow  := NumGet(pathsBuf, offset + 0, "UInt")
                srcAdapterHigh := NumGet(pathsBuf, offset + 4, "Int")
                srcId          := NumGet(pathsBuf, offset + 8, "UInt")

                DllCall("RtlZeroMemory", "Ptr", srcNameBuf.Ptr, "UPtr", 84)
                NumPut("UInt", 1, srcNameBuf, 0)
                NumPut("UInt", 84, srcNameBuf, 4)
                NumPut("UInt", srcAdapterLow, srcNameBuf, 8)
                NumPut("Int", srcAdapterHigh, srcNameBuf, 12)
                NumPut("UInt", srcId, srcNameBuf, 16)

                if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", srcNameBuf.Ptr, "Int") = 0) {
                    gdiName := StrGet(srcNameBuf.Ptr + 20, 32, "UTF-16")
                    if (gdiName != "") {
                        tgtAdapterLow  := NumGet(pathsBuf, offset + 20, "UInt")
                        tgtAdapterHigh := NumGet(pathsBuf, offset + 24, "Int")
                        tgtId          := NumGet(pathsBuf, offset + 28, "UInt")

                        if !pathByGdi.Has(gdiName) {
                            pathByGdi[gdiName] := {
                                tgtLow: tgtAdapterLow,
                                tgtHigh: tgtAdapterHigh,
                                tgtId: tgtId
                            }
                        }

                        if !friendlyByGdi.Has(gdiName) {
                            DllCall("RtlZeroMemory", "Ptr", tgtNameBuf.Ptr, "UPtr", 420)
                            NumPut("UInt", 2, tgtNameBuf, 0)
                            NumPut("UInt", 420, tgtNameBuf, 4)
                            NumPut("UInt", tgtAdapterLow, tgtNameBuf, 8)
                            NumPut("Int", tgtAdapterHigh, tgtNameBuf, 12)
                            NumPut("UInt", tgtId, tgtNameBuf, 16)

                            if (DllCall("user32\DisplayConfigGetDeviceInfo", "Ptr", tgtNameBuf.Ptr, "Int") = 0) {
                                friendly := Trim(StrGet(tgtNameBuf.Ptr + 36, 64, "UTF-16"))
                                if (friendly != "") {
                                    friendlyByGdi[gdiName] := friendly
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    cachedDisplayTopo := { friendly: friendlyByGdi, paths: pathByGdi }
    lastDisplayTopoTick := A_TickCount
    return cachedDisplayTopo
}

GetFriendlyMonitorName(monIdx) {
    gdiName := ""
    try gdiName := MonitorGetName(monIdx)
    if (gdiName = "") {
        return "Display " monIdx
    }

    topo := GetDisplayTopoSnapshot()
    if topo.friendly.Has(gdiName) {
        return topo.friendly[gdiName]
    }

    try {
        monDev := Buffer(840, 0)
        NumPut("UInt", 840, monDev, 0)
        if DllCall("user32\EnumDisplayDevicesW", "Str", gdiName, "UInt", 0, "Ptr", monDev.Ptr, "UInt", 0, "Int") {
            monStr := Trim(StrGet(monDev.Ptr + 72, 128, "UTF-16"))
            if (monStr != "" && monStr != "Generic PnP Monitor" && monStr != "Generic Monitor") {
                return monStr
            }
        }
    }
    return StrReplace(gdiName, "\\.\", "")
}

GetMonitorRefreshRate(monIdx) {
    gdiName := ""
    try gdiName := MonitorGetName(monIdx)
    if (gdiName = "") {
        return 0
    }
    dm := Buffer(220, 0)
    NumPut("UShort", 220, dm, 68)
    if DllCall("user32\EnumDisplaySettingsW", "Str", gdiName, "Int", -1, "Ptr", dm.Ptr, "Int") {
        return NumGet(dm, 184, "UInt")
    }
    return 0
}

GetMonitorHoverInfo(monIdx) {
    priIdx := MonitorGetPrimary()
    name := GetFriendlyMonitorName(monIdx)
    MonitorGet(monIdx, &l, &t, &r, &b)
    w := Abs(r - l)
    h := Abs(b - t)
    hz := GetMonitorRefreshRate(monIdx)
    role := (monIdx = priIdx) ? "Primary" : "Secondary"
    hzStr := (hz > 0) ? (" @ " hz " Hz") : ""
    return "Monitor " monIdx " (" role "): " name " — " w "x" h hzStr
}

GetExtraMonitorAtPoint(x, y) {
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index = priIdx) {
            continue
        }
        try {
            MonitorGet(A_Index, &mLeft, &mTop, &mRight, &mBottom)
            if (x >= mLeft && x < mRight && y >= mTop && y < mBottom) {
                return A_Index
            }
        }
    }
    return 0
}

IsPointOnPrimaryMonitor(x, y) {
    primaryIdx := MonitorGetPrimary()
    MonitorGet(primaryIdx, &mLeft, &mTop, &mRight, &mBottom)
    return (x >= mLeft && x < mRight && y >= mTop && y < mBottom)
}

IsPointOnExtraMonitor(x, y) {
    return (GetExtraMonitorAtPoint(x, y) > 0)
}
OnDisplayOrPowerChange(wParam, lParam, msg, hwnd) {
    global lastDisplayChangeTick
    ; WM_POWERBROADCAST also fires for harmless power events; only a resume from sleep matters here
    if (msg = 0x0218 && wParam != 0x7 && wParam != 0x12) {
        return
    }
    lastDisplayChangeTick := A_TickCount
    SetTimer(HandleDisplayOrPowerChange, -500)               ; a burst of messages becomes one handler run
SetTimer(() => (IsObject(SettingsGui) ? BackdropCheckMonitorNow(SettingsGui.Hwnd, true) : 0), -150)
}

HandleDisplayOrPowerChange() {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, isAutoExtraDimmed, isManualExtraDimOn
    global manualExtraMonSet, cachedHdrState, Active_HDR_Mode, lastHdrCheckTick, lastConnectedMonitorCount, SettingsGui, SettingsActiveTab
    global lastDisplayChangeTick
    static lastSig := ""

    InvalidateDisplayTopoCache()
    newHdr := QueryWindowsPrimaryHdrState()
    newMonCount := GetDetectedMonitorCount()

    ; Some monitors re-announce the same setup again and again (VRR / HDR handshakes). If nothing really changed, leave everything alone.
    sig := newMonCount "|" (newHdr ? "1" : "0")
    Loop newMonCount {
        try {
            MonitorGet(A_Index, &l, &t, &r, &b)
            sig .= "|" l "," t "," r "," b
        }
    }
    if (sig = lastSig) {
        return
    }
    lastSig := sig

    cachedHdrState := newHdr
    Active_HDR_Mode := newHdr
    lastHdrCheckTick := A_TickCount
    lastDisplayChangeTick := A_TickCount
    DebugLogEvent("Display setup changed - " newMonCount " monitor(s) connected, Monitor 1 is in " (newHdr ? "HDR" : "SDR") " mode")

    if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
        PositionPrimaryOverlay()
        if !isManualBlackoutOn {
            StartPrimaryOverlayFade(GetActivePrimaryDimAlpha())
        }
    }
    if (isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0) {
        if (newMonCount <= 1) {
            isAutoExtraDimmed  := false
            isManualExtraDimOn := false
            manualExtraMonSet  := Map()
            StartExtraFade(0)
        } else {
            StartExtraFade(GetActiveExtraDimAlpha())
        }
    }
    RearmManualWakeAnchors()
    RegisterAllMonitorHotkeys()
    SetupTrayMenu()
    SyncLiveHdrIndicators()

    if (newMonCount != lastConnectedMonitorCount) {
        lastConnectedMonitorCount := newMonCount
        if IsObject(SettingsGui) {
            savedTab := SettingsActiveTab
            CloseSettingsGui()
            OpenSettingsGui(savedTab)
        }
    }
}
