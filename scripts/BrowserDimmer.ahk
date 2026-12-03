; ==============================================================================
; BrowserDimmer.ahk  -  Browser tab / toolbar dimmer: one click-through overlay per browser window
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (24, feather helpers added):
;   BrowserChromeApplySettings, BrowserChromeIsBrowserExe, BrowserChromeClass,
;   BrowserChromeIsMainWindow, BrowserMonitorDimEnabled, BrowserChromeScan, BrowserChromeCreate,
;   BrowserChromeClear, BrowserChromeRect, BrowserChromePlace, BrowserHasToolbarPopup,
;   BrowserChromeKeys, BrowserIsAddressBarFocused, BrowserChromeTick
; ==============================================================================

BrowserChromeApplySettings() {
    global Browser_Dim_Enabled, BrowserScanTick, BrowserPreviewUntil
    BrowserScanTick := 0
    if (Browser_Dim_Enabled || A_TickCount < BrowserPreviewUntil) {
        SetTimer(BrowserChromeTick, 50)
    } else {
        SetTimer(BrowserChromeTick, 0)
        BrowserChromeClear()
    }
}

BrowserChromeIsBrowserExe(exe) {
    global Browser_Processes
    static known := ["chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "opera.exe", "vivaldi.exe"
        , "chromium.exe", "thorium.exe", "arc.exe", "browser.exe", "whale.exe", "slimjet.exe", "maxthon.exe"
        , "iridium.exe", "catsxp.exe", "comet.exe", "dia.exe", "librewolf.exe", "waterfox.exe", "floorp.exe"
        , "zen.exe", "mullvadbrowser.exe", "palemoon.exe", "basilisk.exe", "seamonkey.exe"
        , "duckduckgo.exe", "qqbrowser.exe", "ucbrowser.exe", "360chrome.exe"]
    for list in [Browser_Processes, known] {
        for p in list {
            if (p = exe) {
                return true
            }
        }
    }
    return false
}

BrowserChromeClass(hwnd) {
    buf := Buffer(512, 0)
    DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", buf, "Int", 256)
    return StrGet(buf, "UTF-16")
}

; True only for real browser windows (menus, tooltips, suggestion lists and picture-in-picture are skipped)
BrowserChromeIsMainWindow(hwnd) {
    if (!DllCall("IsWindowVisible", "Ptr", hwnd, "Int") || DllCall("IsIconic", "Ptr", hwnd, "Int")) {
        return false
    }
    if DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr") {                 ; owned window = popup / dialog
        return false
    }
    style := DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -16, "Ptr")
    exStyle := DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -20, "Ptr")
    if (!(style & 0x20000) || (exStyle & 0x080000A0)) {                      ; needs a minimize box; no tool / no-activate / click-through
        return false
    }
    cls := BrowserChromeClass(hwnd)
    if (InStr(cls, "Chrome_WidgetWin") != 1 && cls != "MozillaWindowClass") {
        return false
    }
    cloaked := 0
    DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
    if (cloaked || DllCall("GetWindowTextLengthW", "Ptr", hwnd, "Int") = 0 || !BrowserChromeIsBrowserExe(WinGetProcessName(hwnd))) {
        return false
    }
    WinGetPos(, , &w, &h, hwnd)
    return (w >= 400 && h >= 250)
}

; True when dimming is turned on for this monitor (0 = unknown monitor, treated as on)
BrowserMonitorDimEnabled(monIdx) {
    global Primary_Auto_Enabled
    if !ZoneDimming.MonitorAwareEnabled {
        return true
    }
    if (monIdx <= 0) {
        return true
    }
    if (monIdx = MonitorGetPrimary()) {
        return !!Primary_Auto_Enabled
    }
    return !!GetExtraMonSetting(monIdx, "Auto")
}
; Adds overlays for new browser windows and removes those of closed / minimized ones.
; Browsers on a monitor with dimming turned off, or outside the monitors chosen on the Browser tab, get no overlay.

BrowserChromeDebugYandex(hwnd) {
    static seen := Map()
    if (WinGetProcessName(hwnd) != "browser.exe" || !DllCall("IsWindowVisible", "Ptr", hwnd, "Int")
        || DllCall("GetWindowTextLengthW", "Ptr", hwnd, "Int") = 0) {
        return
    }
    style := DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -16, "Ptr") & 0xFFFFFFFF
    exStyle := DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -20, "Ptr") & 0xFFFFFFFF
    owner := DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr")
    WinGetPos(, , &w, &h, hwnd)
    msg := "cls=" BrowserChromeClass(hwnd) " style=0x" Format("{:X}", style) " ex=0x" Format("{:X}", exStyle)
        . " owner=" owner " size=" w "x" h " isMain=" (BrowserChromeIsMainWindow(hwnd) ? 1 : 0)
        . " monAllowed=" (ZoneDimming.BrowserMonitorAllowed(GetWindowMonitorIndex(hwnd)) ? 1 : 0)
    if seen.Has(hwnd "|" msg) {
        return
    }
    seen[hwnd "|" msg] := 1
    DebugLogEvent("Yandex window: " msg, "WARN")
}

BrowserChromeScan() {
    global BrowserOverlays, BrowserPreviewUntil
    found := Map()
    preview := (A_TickCount < BrowserPreviewUntil)     ; the Browser tab preview ignores the per-monitor Auto dim switch, but not the chosen monitors
    for hwnd in WinGetList() {
        try BrowserChromeDebugYandex(hwnd)
        try {
            if BrowserChromeIsMainWindow(hwnd) {
                winMon := GetWindowMonitorIndex(hwnd)
                ; [browser-monitor-fix] The "Browser dimming on" monitor choice (Browser tab) was saved but never checked here
                if (ZoneDimming.BrowserMonitorAllowed(winMon) && (preview || BrowserMonitorDimEnabled(winMon))) {
                    found[hwnd] := true
                }
            }
        }
    }
    gone := []
    for hwnd, e in BrowserOverlays {
        if !found.Has(hwnd) {
            gone.Push(hwnd)
        }
    }
    for hwnd in gone {
        try BrowserChromeFreeMask(BrowserOverlays[hwnd])
        try BrowserOverlays[hwnd].ov.Destroy()
        BrowserOverlays.Delete(hwnd)
    }
    for hwnd, _ in found {
        try {
            if !BrowserOverlays.Has(hwnd) {
                BrowserOverlays[hwnd] := BrowserChromeCreate(hwnd)
            }
            BrowserOverlays[hwnd].mon := GetWindowMonitorIndex(hwnd)
        } catch as err {
            DebugLogEvent("Browser dimmer: could not create an overlay - " err.Message, "WARN")
        }
    }
}

; per = true: the overlay uses a per-pixel alpha mask (UpdateLayeredWindow) so its bottom edge can be feathered.
; A window that was given SetLayeredWindowAttributes can never use UpdateLayeredWindow, so the two modes need two different windows.
BrowserChromeNewOv(per) {
    oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
    try {
        ov := Gui("-Caption +ToolWindow -DPIScale +E0x20 +E0x80000 +E0x08000000", "")
        ov.BackColor := "000000"
        if !per {
            DllCall("SetLayeredWindowAttributes", "Ptr", ov.Hwnd, "UInt", 0, "UChar", 0, "UInt", 2)
        }
        DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", ov.Hwnd, "UInt", 3, "Int*", 1, "UInt", 4)    ; no show / hide animation
    } finally {
        if oldCtx {
            DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
        }
    }
    return ov
}

BrowserChromeCreate(hwnd) {
    ov := BrowserChromeNewOv(false)
    proc := ""
    try proc := WinGetProcessName(hwnd)
    return { hwnd: hwnd, ov: ov, alpha: 0, shownAlpha: -1, shown: false, typing: false, mon: 0, off: -1
        , x: 0, y: 0, w: 0, h: 0, bh: 0, gx: 0, gy: 0, gw: 0, gh: 0, last: A_TickCount
        , sizeKey: "", measTick: 0, popTick: 0, pop: false
        , proc: proc, fe: 0, per: false, hbm: 0, mdc: 0, obm: 0, mkey: "", built: false }
}

; Switches an overlay between plain uniform alpha and the feathered per-pixel mode (a new window is needed for that)
BrowserChromeSetMode(e, per) {
    if (e.per = per) {
        return
    }
    BrowserChromeFreeMask(e)
    try e.ov.Destroy()
    e.ov := BrowserChromeNewOv(per)
    e.per := per
    e.shown := false
    e.shownAlpha := -1
    e.gw := 0
    e.gh := 0
}

BrowserChromeFreeMask(e) {
    if !e.HasProp("mdc") {
        return
    }
    if e.mdc {
        if e.obm {
            DllCall("gdi32\SelectObject", "Ptr", e.mdc, "Ptr", e.obm)
        }
        DllCall("gdi32\DeleteDC", "Ptr", e.mdc)
    }
    if e.hbm {
        DllCall("gdi32\DeleteObject", "Ptr", e.hbm)
    }
    e.mdc := 0
    e.hbm := 0
    e.obm := 0
    e.built := false
    e.mkey := ""
}

; smoothstep ramp, index 1 = fully clear ... n = nearly solid
BrowserRamp(n) {
    a := []
    Loop n {
        t := (A_Index - 0.5) / n
        a.Push(t * t * (3 - 2 * t))
    }
    return a
}

BrowserFillSpan(ptr, count, val) {
    if (count < 1) {
        return
    }
    NumPut("UInt", val, ptr, 0)
    done := 1
    while (done < count) {
        n := Min(done, count - done)
        DllCall("kernel32\RtlMoveMemory", "Ptr", ptr + done * 4, "Ptr", ptr, "UPtr", n * 4)
        done += n
    }
}

; Ramp height of the feathered bottom edge in the current overlay size
BrowserChromeRampRows(e) {
    return Min(Abs(e.fe), Max(0, e.h - 1))
}

; Black mask: solid rows on top, then BrowserChromeRampRows rows fading out towards the bottom edge. True when (re)built.
BrowserChromeEnsureMask(e) {
    w := e.w
    h := e.h
    n := BrowserChromeRampRows(e)
    key := w "x" h "|" n
    if (e.built && key = e.mkey) {
        return false
    }
    BrowserChromeFreeMask(e)
    stride := w * 4
    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    bi := Buffer(40, 0)
    NumPut("UInt", 40, bi, 0)
    NumPut("Int", w, bi, 4)
    NumPut("Int", -h, bi, 8)
    NumPut("UShort", 1, bi, 12)
    NumPut("UShort", 32, bi, 14)
    bits := 0
    hbm := DllCall("gdi32\CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
    mdc := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdc, "Ptr")
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    if (!hbm || !bits || !mdc) {
        if hbm {
            DllCall("gdi32\DeleteObject", "Ptr", hbm)
        }
        if mdc {
            DllCall("gdi32\DeleteDC", "Ptr", mdc)
        }
        return false
    }
    e.obm := DllCall("gdi32\SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
    e.hbm := hbm
    e.mdc := mdc
    solid := Max(1, h - n)
    BrowserFillSpan(bits, w, 0xFF000000)
    Loop solid - 1 {
        DllCall("kernel32\RtlMoveMemory", "Ptr", bits + A_Index * stride, "Ptr", bits, "UPtr", stride)
    }
    ramp := BrowserRamp(n)
    Loop n {
        j := A_Index - 1
        BrowserFillSpan(bits + (solid + j) * stride, w, Round(255 * ramp[n - j]) << 24)
    }
    e.mkey := key
    e.built := true
    return true
}

; withBitmap: hand the mask to the window; otherwise only change the overall opacity (the fade)
BrowserChromeULW(e, withBitmap) {
    blend := Buffer(4, 0)
    NumPut("UChar", e.alpha, blend, 2)    ; SourceConstantAlpha: dim level x fade
    NumPut("UChar", 1, blend, 3)          ; AC_SRC_ALPHA: use the per-pixel alpha of the mask
    if withBitmap {
        sz := Buffer(8, 0)
        NumPut("Int", e.w, sz, 0)
        NumPut("Int", e.h, sz, 4)
        src := Buffer(8, 0)
        DllCall("UpdateLayeredWindow", "Ptr", e.ov.Hwnd, "Ptr", 0, "Ptr", 0, "Ptr", sz, "Ptr", e.mdc, "Ptr", src, "UInt", 0, "Ptr", blend, "UInt", 2)
    } else {
        DllCall("UpdateLayeredWindow", "Ptr", e.ov.Hwnd, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Ptr", 0, "UInt", 0, "Ptr", blend, "UInt", 2)
    }
}

BrowserChromeClear() {
    global BrowserOverlays
    for hwnd, e in BrowserOverlays {
        try BrowserChromeFreeMask(e)
        try e.ov.Destroy()
    }
    BrowserOverlays := Map()
}

; Works out the strip above the web page (physical pixels). False = nothing to cover (minimized, fullscreen...).
BrowserChromeRect(e) {
    global Browser_Dim_FallbackH, BrowserPreviewUntil, BrowserPreviewH
    hwnd := e.hwnd
    if (!DllCall("IsWindowVisible", "Ptr", hwnd, "Int") || DllCall("IsIconic", "Ptr", hwnd, "Int")) {
        return false
    }
    cloaked := 0
    DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
    if cloaked {
        return false
    }
    rcWin := Buffer(16, 0)
    if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rcWin, "Int") {
        return false
    }
    monInfo := Buffer(40, 0)
    NumPut("UInt", 40, monInfo)
    hMon := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    if !DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", monInfo, "Int") {
        return false
    }
    ; Fullscreen = the window is exactly the size of its monitor
    isFull := true
    Loop 4 {
        if (Abs(NumGet(rcWin, (A_Index - 1) * 4, "Int") - NumGet(monInfo, A_Index * 4, "Int")) > 1) {
            isFull := false
        }
    }
    if isFull {
        return false
    }
    ; Visible frame (without the invisible resize borders)
    rcVis := Buffer(16, 0)
    if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", rcVis, "UInt", 16, "Int") != 0) {
        rcVis := rcWin
    }
    L := NumGet(rcVis, 0, "Int")
    T := NumGet(rcVis, 4, "Int")
    R := NumGet(rcVis, 8, "Int")
    B := NumGet(rcVis, 12, "Int")
    if DllCall("IsZoomed", "Ptr", hwnd, "Int") {        ; maximized: never spill onto a neighbouring monitor
        L := Max(L, NumGet(monInfo, 20, "Int"))
        T := Max(T, NumGet(monInfo, 24, "Int"))
        R := Min(R, NumGet(monInfo, 28, "Int"))
        B := Min(B, NumGet(monInfo, 32, "Int"))
    }
  dpi := DllCall("GetDpiForWindow", "Ptr", hwnd, "UInt")
    scale := (dpi ? dpi : 96) / 96

    off := -1
    if ZoneDimming.PerBrowserHeightEnabled {
        procName := ""
        try procName := WinGetProcessName(hwnd)
        customH := ZoneDimming.ResolveToolbarHeight(procName, -1)
        if (customH > 0) {
            off := Round(customH * scale)
        }
    }

    ; Chromium browsers: measure where the web page starts (unless overridden per-browser above)
    sizeKey := (R - L) "x" (B - T)
    if (off >= 0) {
        ; resolved by per-browser height override
    } else if (e.off >= 0 && e.sizeKey = sizeKey && (A_TickCount - e.measTick) < 750) {
        off := e.off        ; measured a moment ago and the window size is the same - skip the child-window scan
    } else if (InStr(BrowserChromeClass(hwnd), "Chrome_WidgetWin") = 1) {
        e.sizeKey := sizeKey
        e.measTick := A_TickCount
        maxOff := Min(Round(260 * scale), (B - T) // 2)
        bestArea := 0
        rcChild := Buffer(16, 0)
        try {
            for child in WinGetControlsHwnd(hwnd) {
                if (!DllCall("IsWindowVisible", "Ptr", child, "Int") || BrowserChromeClass(child) != "Chrome_RenderWidgetHostHWND") {
                    continue
                }
                if !DllCall("GetWindowRect", "Ptr", child, "Ptr", rcChild, "Int") {
                    continue
                }
                top := NumGet(rcChild, 4, "Int")
                area := (NumGet(rcChild, 8, "Int") - NumGet(rcChild, 0, "Int")) * (NumGet(rcChild, 12, "Int") - top)
                if (area > bestArea && top - T >= 0 && top - T <= maxOff) {
                    bestArea := area
                    off := top - T
                }
            }
        }
        if (off >= 0) {
            e.off := off
        } else {
            off := e.off        ; last good measurement
        }
    }
    ; Firefox family, or nothing measurable yet: use the fallback height
    if (off < 0) {
        fallback := (A_TickCount < BrowserPreviewUntil) ? BrowserPreviewH : Browser_Dim_FallbackH
        off := Round(fallback * scale)
    }
    if (e.proc = "") {
        try e.proc := WinGetProcessName(hwnd)
    }

    if (e.proc = "browser.exe" && (!e.HasOwnProp("dbgKey") || e.dbgKey != sizeKey "|" off)) {
        e.dbgKey := sizeKey "|" off
        DebugLogEvent("Yandex toolbar: off=" off " measured=" e.off " class=" BrowserChromeClass(hwnd) " perBrowserH=" (ZoneDimming.PerBrowserHeightEnabled ? "on" : "off"), "WARN")
    }

    feather := 0
    try feather := Round(ZoneDimming.ResolveFeather(e.proc) * scale)
    e.x := L
    e.y := T
    e.w := R - L
    e.h := Min(off, B - T)
    e.bh := e.h                      ; the toolbar strip itself (hover / popup checks use this, not the feather)
    if (e.h < 6 || e.w < 100) {
        return false
    }
    ; feather of the bottom edge: positive = the dim fades out BELOW the strip, negative = the strip itself fades out upwards
    if (feather > 0) {
        feather := Min(feather, Max(0, (B - T) - e.h))
        e.h += feather
    }
    e.fe := feather
    BrowserChromeSetMode(e, feather != 0)
    return true
}


; Shows / hides / moves one overlay and keeps it owned directly above its browser window
BrowserChromePlace(e) {
    ovHwnd := e.ov.Hwnd
    if (e.alpha <= 0) {
        if e.shown {
            DllCall("ShowWindow", "Ptr", ovHwnd, "Int", 0)
            e.shown := false
        }
        return
    }
    ; Owning ovHwnd to e.hwnd guarantees Windows never puts the browser in front of its own overlay on click
    if (DllCall("GetWindowLongPtr", "Ptr", ovHwnd, "Int", -8, "Ptr") != e.hwnd) {
        DllCall("SetWindowLongPtr", "Ptr", ovHwnd, "Int", -8, "Ptr", e.hwnd, "Ptr")
        e.shown := false
    }
    if (e.alpha != e.shownAlpha) {
        if !e.per {
            DllCall("SetLayeredWindowAttributes", "Ptr", ovHwnd, "UInt", 0, "UChar", e.alpha, "UInt", 2)
        } else if e.built {
            BrowserChromeULW(e, false)
        }
        e.shownAlpha := e.alpha
    }
    prev := DllCall("GetWindow", "Ptr", e.hwnd, "UInt", 3, "Ptr")        ; the window right above the browser
    changed := (!e.shown || e.gx != e.x || e.gy != e.y || e.gw != e.w || e.gh != e.h)
    maskStale := (e.per && (!e.built || e.mkey != (e.w "x" e.h "|" BrowserChromeRampRows(e))))
    if (!changed && !maskStale && prev = ovHwnd) {
        return
    }
    wasShown := e.shown
    flags := 0x0050        ; SWP_NOACTIVATE | SWP_SHOWWINDOW
    after := 0
    if (prev = ovHwnd) {
        flags |= 0x0004    ; SWP_NOZORDER
    } else if prev {
        after := prev
    } else if (DllCall("GetWindowLongPtr", "Ptr", e.hwnd, "Int", -20, "Ptr") & 0x8) {
        after := -1        ; HWND_TOPMOST if browser itself is AlwaysOnTop
    }
    DllCall("SetWindowPos", "Ptr", ovHwnd, "Ptr", after, "Int", e.x, "Int", e.y, "Int", e.w, "Int", e.h, "UInt", flags)
    if e.per {
        rebuilt := BrowserChromeEnsureMask(e)
        if (rebuilt || !wasShown) {
            BrowserChromeULW(e, true)
        }
    }
    e.shown := true
    e.gx := e.x
    e.gy := e.y
    e.gw := e.w
    e.gh := e.h
}

; True while a browser menu, address-bar dropdown, bookmark folder, or extension popup is open
BrowserHasToolbarPopup(hwnd, e) {
    global BrowserOverlays
    rc := Buffer(16, 0)
    cls := Buffer(128, 0)
    dpi := DllCall("GetDpiForWindow", "Ptr", hwnd, "UInt")
    scale := (dpi ? dpi : 96) / 96
    maxPopupTop := e.y + e.bh + Round(120 * scale)
    for pop in WinGetList() {
        if (pop = hwnd) {
            continue
        }
        ; Skip our own dim overlays (BrowserOverlays is keyed by browser hwnd, not overlay hwnd)
        isOwnOverlay := false
        for _, entry in BrowserOverlays {
            if (entry.ov.Hwnd = pop) {
                isOwnOverlay := true
                break
            }
        }
        if isOwnOverlay {
            continue
        }
        if !DllCall("IsWindowVisible", "Ptr", pop, "Int") {
            continue
        }
        owner := DllCall("GetWindow", "Ptr", pop, "UInt", 4, "Ptr")
        rootOwner := DllCall("GetAncestor", "Ptr", pop, "UInt", 3, "Ptr")
        if (owner != hwnd && rootOwner != hwnd) {
            continue
        }
        n := DllCall("GetClassNameW", "Ptr", pop, "Ptr", cls, "Int", 64, "Int")
        cName := n ? StrGet(cls, n, "UTF-16") : ""
        if (cName = "tooltips_class32") {        ; ignore webpage hover tooltips
            continue
        }
        if !DllCall("GetWindowRect", "Ptr", pop, "Ptr", rc, "Int") {
            continue
        }
        popTop := NumGet(rc, 4, "Int")
        w := NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int")
        h := NumGet(rc, 12, "Int") - popTop
        ; Must be large enough to be a real menu/dropdown (not a link status bubble) and near the top toolbar
        if (w < 80 || h < 32 || popTop > maxPopupTop) {
            continue
        }
        try {
            titleBuf := Buffer(128, 0)
            DllCall("GetWindowTextW", "Ptr", pop, "Ptr", titleBuf, "Int", 63)
            title := StrGet(titleBuf, "UTF-16")
            if InStr(title, "Picture in picture") || InStr(title, "Picture-in-picture") {
                continue
            }
        }
        return true
    }
    return false
}
; Keyboard shortcuts that use the tabs / address bar / find bar. isTyping = stays awake while typing.
BrowserChromeKeys(&isTyping) {
    isTyping := false
    if (GetKeyState("F6", "P") || (GetKeyState("Alt", "P") && GetKeyState("d", "P"))) {
        isTyping := true
        return true
    }
    if GetKeyState("Ctrl", "P") {
        for k in ["l", "t", "k", "e", "n", "f"] {
            if GetKeyState(k, "P") {
                isTyping := true
                return true
            }
        }
        for k in ["w", "Tab", "PgUp", "PgDn", "1", "2", "3", "4", "5", "6", "7", "8", "9"] {
            if GetKeyState(k, "P") {
                return true
            }
        }
    }
    return false
}

; Checks via UI Automation if the address bar, search box, or find bar inside the toolbar strip has keyboard focus
; Returns 1 = focused in strip, 0 = focused elsewhere, -1 = UIA unavailable (use fallback state)
BrowserIsAddressBarFocused(e) {
    global Browser_Dim_UseUIA
    static uia := 0, uiaFailed := false, lastCheck := 0, lastHwnd := 0, lastRes := -1
    if !Browser_Dim_UseUIA {
        return -1        ; UI Automation is off: BrowserChromeTick falls back to its key / click checks
    }
    now := A_TickCount
    if (e.hwnd = lastHwnd && (now - lastCheck) < 120) {
        return lastRes
    }
    lastHwnd := e.hwnd
    lastCheck := now
    if uiaFailed {
        lastRes := -1
        return -1
    }
    if !uia {
        try {
            uia := ComObject("{ff48dba4-60ef-4201-aa87-54103eef594e}", "{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")
        } catch {
            uiaFailed := true
            lastRes := -1
            return -1
        }
    }
    el := 0
    try {
        if (ComCall(8, uia, "Ptr*", &el) != 0 || !el) {        ; IUIAutomation::GetFocusedElement
            lastRes := -1
            return -1
        }
        ctrlType := 0
        ComCall(21, el, "Int*", &ctrlType)                      ; get_CurrentControlType (50004=Edit, 50003=ComboBox)
        if (ctrlType != 50004 && ctrlType != 50003) {
            lastRes := 0
            return 0
        }
        rc := Buffer(16, 0)
        if (ComCall(43, el, "Ptr", rc) != 0) {                  ; get_CurrentBoundingRectangle
            lastRes := -1
            return -1
        }
        l := NumGet(rc, 0, "Int")
        t := NumGet(rc, 4, "Int")
        r := NumGet(rc, 8, "Int")
        b := NumGet(rc, 12, "Int")
        if (r <= l || b <= t) {
            lastRes := -1
            return -1
        }
        midX := (l + r) // 2
        midY := (t + b) // 2
        lastRes := (midX >= e.x && midX < e.x + e.w && midY >= e.y && midY < e.y + e.bh) ? 1 : 0
        return lastRes
    } catch {
        lastRes := -1
        return -1
    } finally {
        if el {
            ObjRelease(el)
        }
    }
}

; The only timer of this feature: finds windows, handles hover / keys / focus / open menus, fades and positions overlays
BrowserChromeTick() {
    global BrowserOverlays, BrowserScanTick, BrowserPreviewUntil, BrowserPreviewPct, BrowserPreviewFadeMs
    global Browser_Dim_Enabled, Browser_Dim_Percent, Browser_Dim_Delay_Sec, Browser_Dim_VideoOnly, Browser_Dim_Fade_Ms
    global isSessionLocked, isAutomationPaused
    static lastTick := 0
    now := A_TickCount
    dt := lastTick ? Max(1, Min(250, now - lastTick)) : 33
    lastTick := now

    preview := (now < BrowserPreviewUntil)
    if (isSessionLocked || (!Browser_Dim_Enabled && !preview)) {
        lastTick := 0
        BrowserChromeClear()
        if (!Browser_Dim_Enabled && !preview) {
            SetTimer(BrowserChromeTick, 0)
        }
        return
    }
    blocked := false
    videoMons := ""
    if !preview {
        blocked := isAutomationPaused || IsExcludedProcessRunning()
        if (Browser_Dim_VideoOnly && !blocked) {
            videoMons := GetMoviePlayingMonitorsCached()
        }
    }
   dragging := IsWindowDragActive()    ; [smooth-1]
    static inTick := false
    if inTick {
        return
    }
    inTick := true
    oldCtx := 0
    try {
        if (!dragging && now - BrowserScanTick >= 500) {
            BrowserScanTick := now
            BrowserChromeScan()
        }
        if (BrowserOverlays.Count = 0) {
            return
        }
        oldCtx := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")    ; real pixels on mixed-scaling setups
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        cx := NumGet(pt, 0, "Int")
        cy := NumGet(pt, 4, "Int")
        under := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
        underRoot := under ? DllCall("GetAncestor", "Ptr", under, "UInt", 2, "Ptr") : 0
        underOwner := under ? DllCall("GetAncestor", "Ptr", under, "UInt", 3, "Ptr") : 0
        fg := DllCall("GetForegroundWindow", "Ptr")
        fgOwner := fg ? DllCall("GetAncestor", "Ptr", fg, "UInt", 3, "Ptr") : 0
        keyUsed := BrowserChromeKeys(&typingKey)
        delayMs := Max(1, Browser_Dim_Delay_Sec) * 1000
        pct := preview ? BrowserPreviewPct : Browser_Dim_Percent
        full := Round(Max(0, Min(100, pct)) * 2.55)
        fadeMs := preview ? (IsSet(BrowserPreviewFadeMs) ? BrowserPreviewFadeMs : 350) : (IsSet(Browser_Dim_Fade_Ms) ? Browser_Dim_Fade_Ms : 350)
        step := (fadeMs <= 0) ? 255 : Max(1, Round(255 * dt / fadeMs))

       for hwnd, e in BrowserOverlays {
            try {
                if (dragging && fgOwner = hwnd) {
                    ; [smooth-1] this browser is being moved / resized: drop its overlay at once and skip the UI Automation + popup scans
                    e.typing := false
                    e.alpha := 0
                    e.last := now
                    BrowserChromePlace(e)
                    continue
                }
                if blocked {
                    e.typing := false
                    if (e.alpha > 0) {
                        e.alpha := Max(0, e.alpha - step)
                        BrowserChromePlace(e)
                    }
                    continue
                }
                                if !BrowserChromeRect(e) {
                    e.alpha := 0
                    if (fgOwner = hwnd) {
                        e.last := now        ; only the focused window gets a fresh delay when it comes back
                    }
                    e.typing := false
                    BrowserChromePlace(e)
                    continue
                }
                isFg := (fgOwner = hwnd)
                inStrip := (cx >= e.x && cx < e.x + e.w && cy >= e.y && cy < e.y + e.bh)
                hoverStrip := (inStrip && (underOwner = hwnd || underRoot = hwnd))
                hasPopup := false
                if isFg {
                    if (now - e.popTick >= 150) {        ; the popup scan walks every window: ~7x per second is plenty
                        e.popTick := now
                        e.pop := BrowserHasToolbarPopup(hwnd, e)
                    }
                    hasPopup := e.pop
                } else {
                    e.pop := false
                }

                addrFocused := false
                if isFg {
                    uiaFocus := BrowserIsAddressBarFocused(e)
                    if (uiaFocus >= 0) {
                        addrFocused := (uiaFocus = 1)
                        e.typing := addrFocused
                    } else {
                        if ((hoverStrip && GetKeyState("LButton", "P")) || (keyUsed && typingKey) || hasPopup) {
                            e.typing := true
                        }
                        if (e.typing && (!hasPopup && (GetKeyState("Enter", "P") || GetKeyState("Escape", "P") || (GetKeyState("LButton", "P") && !hoverStrip)))) {
                            e.typing := false
                        }
                        addrFocused := e.typing
                    }
                } else {
                    e.typing := false
                }

                ; Awake while hovering strip, a toolbar menu/dropdown is open, a shortcut is pressed, or address bar is selected
                awake := hoverStrip || hasPopup || (isFg && keyUsed) || addrFocused
                if awake {
                    e.last := now
                }
                if preview {
                    want := true
                } else {
                    want := !blocked && !awake && (now - e.last) >= delayMs
                    if (want && Browser_Dim_VideoOnly) {
                        want := IsObject(videoMons) && videoMons.Has(e.mon)
                    }
                }
                target := want ? full : 0
                if (e.alpha < target) {
                    e.alpha := Min(target, e.alpha + step)
                } else if (e.alpha > target) {
                    e.alpha := Max(target, e.alpha - step)
                }
                BrowserChromePlace(e)
            }
        }
   } finally {
        if oldCtx {
            DllCall("SetThreadDpiAwarenessContext", "Ptr", oldCtx, "Ptr")
        }
        inTick := false
    }
}