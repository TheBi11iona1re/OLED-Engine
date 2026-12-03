#Requires AutoHotkey v2.0

class ZoneDimming {
    ; --- Active Saved Settings ---
    static MonitorAwareEnabled    := true
    static PerBrowserHeightEnabled := false
    static BrowserHeights          := ZoneDimming._CreateCaseInsensitiveMap()
    static MonitorMask             := 0      ; browser dimming as a whole: 0 = all monitors, else bit n-1 set = monitor n is included
    static GlobalFeather           := 0      ; px, bottom edge of the toolbar overlay. + = fades out below the strip, - = fades inside it
    static BrowserFeathers         := ZoneDimming._CreateCaseInsensitiveMap()   ; per-browser feather (used with the per-browser heights)

    ; Known browsers: [exe, display name, suggested toolbar height at 100% scaling (estimates, check with Test Dim)]
    static KnownBrowsers := [
        ["brave.exe", "Brave", 85], ["chrome.exe", "Chrome", 85], ["msedge.exe", "Edge", 85],
        ["firefox.exe", "Firefox", 90], ["vivaldi.exe", "Vivaldi", 100], ["zen.exe", "Zen", 45],
        ["opera.exe", "Opera", 80], ["browser.exe", "Yandex", 80], ["arc.exe", "Arc", 70],
        ["chromium.exe", "Chromium", 85], ["librewolf.exe", "LibreWolf", 90], ["waterfox.exe", "Waterfox", 90],
        ["thorium.exe", "Thorium", 85], ["floorp.exe", "Floorp", 90], ["duckduckgo.exe", "DuckDuckGo", 75],
        ["palemoon.exe", "Pale Moon", 85], ["seamonkey.exe", "SeaMonkey", 110], ["whale.exe", "Whale", 90],
        ["maxthon.exe", "Maxthon", 85], ["qqbrowser.exe", "QQ Browser", 85], ["ucbrowser.exe", "UC Browser", 85],
        ["360chrome.exe", "360 Browser", 85], ["mullvadbrowser.exe", "Mullvad Browser", 90],
        ["basilisk.exe", "Basilisk", 85], ["slimjet.exe", "Slimjet", 85], ["iridium.exe", "Iridium", 85]
    ]

    ; --- UI Draft & Runtime State ---
    static _DraftMonitorAware      := true
    static _DraftPerBrowser        := false
    static _DraftHeights           := ZoneDimming._CreateCaseInsensitiveMap()
    static _DraftFeather           := 0
    static _DraftMonMask           := 0
    static _MonChoices             := []     ; mask behind each entry of the "Show on" drop-down
    static _DraftFeathers          := ZoneDimming._CreateCaseInsensitiveMap()
    static _MsgHooked              := false
    static _IsDirty                := false
    static _Loading                := false     ; true while the boxes are being filled from a row (not a user edit)
    static _Controls               := Map()

    ; --- Integration Callbacks (wired from OLED Engine.ahk) ---
    static OnDirtyCallback           := ""   ; Called when user edits a setting (enables Apply button)
    static OnSettingsAppliedCallback := ""   ; Called after Apply / Save & Close
    static MonitorEnabledProvider    := ""   ; Optional fn(monIdx) -> Bool

    static _CreateCaseInsensitiveMap() {
        m := Map()
        m.CaseSense := "Off"
        return m
    }

    static _CloneMap(src) {
        dst := ZoneDimming._CreateCaseInsensitiveMap()
        for k, v in src {
            dst[k] := v
        }
        return dst
    }

        static _NormalizeProcName(name) {
        clean := Trim(name)
        if (clean = "")
            return ""
        if RegExMatch(clean, "\(([^()\s]+)\)\s*$", &pm)      ; "Yandex (browser.exe)" -> browser.exe
            clean := Trim(pm[1])
        for b in ZoneDimming.KnownBrowsers {                  ; "Yandex" -> browser.exe
            if (StrLower(clean) = StrLower(b[2]))
                return b[1]
        }
        if !RegExMatch(clean, "i)\.exe$")
            clean .= ".exe"
        return StrLower(clean)
    }

    static _BrowserName(proc) {      ; short name for the drop-down box
        for b in ZoneDimming.KnownBrowsers {
            if (b[1] = proc)
                return b[2]
        }
        return proc
    }

    static _BrowserLabel(proc) {     ; table text, e.g. "Yandex (browser.exe)"
        n := ZoneDimming._BrowserName(proc)
        return (n = proc) ? proc : n " (" proc ")"
    }

    static _SuggestedHeight(proc) {
        for b in ZoneDimming.KnownBrowsers {
            if (b[1] = proc)
                return b[3]
        }
        return 0
    }

    static _GetConfigPath() {
        cfgDir := A_ScriptDir "\config"
        if !DirExist(cfgDir) {
            try DirCreate(cfgDir)
        }
        return cfgDir "\zone_dimming.ini"
    }

    ; =========================================================================
    ; 1. Initialization & Portable Config Persistence (config\zone_dimming.ini)
    ; =========================================================================
    static Init(onDirty := "", onApplied := "", monitorEnabledFn := "") {
        ZoneDimming.OnDirtyCallback           := onDirty
        ZoneDimming.OnSettingsAppliedCallback := onApplied
        ZoneDimming.MonitorEnabledProvider    := monitorEnabledFn
        ZoneDimming.LoadConfig()
        ZoneDimming.DiscardDraft()
    }

    static LoadConfig() {
        ini := ZoneDimming._GetConfigPath()
        ZoneDimming.MonitorAwareEnabled     := Integer(IniRead(ini, "BrowserDimming", "MonitorAwareEnabled", 1)) != 0
        ZoneDimming.PerBrowserHeightEnabled := Integer(IniRead(ini, "BrowserDimming", "PerBrowserHeightEnabled", 0)) != 0

        loaded := ZoneDimming._CreateCaseInsensitiveMap()
        rawSection := IniRead(ini, "PerBrowserHeights", , "")
        if (rawSection != "") {
            for line in StrSplit(rawSection, "`n", "`r") {
                eqPos := InStr(line, "=")
                if !eqPos
                    continue
                proc := ZoneDimming._NormalizeProcName(SubStr(line, 1, eqPos - 1))
                val  := Trim(SubStr(line, eqPos + 1))
                if (proc != "" && IsInteger(val)) {
                    px := Integer(val)
                    if (px >= 20 && px <= 400)
                        loaded[proc] := px
                }
            }
        }
        ZoneDimming.BrowserHeights := loaded

        v := IniRead(ini, "BrowserDimming", "Feather", 0)
        ZoneDimming.GlobalFeather := IsInteger(v) ? Max(-200, Min(200, Integer(v))) : 0
        v := IniRead(ini, "BrowserDimming", "MonitorMask", 0)
        ZoneDimming.MonitorMask := (IsInteger(v) && Integer(v) > 0) ? Integer(v) : 0
        feathers := ZoneDimming._CreateCaseInsensitiveMap()
        rawFe := IniRead(ini, "PerBrowserFeathers", , "")
        if (rawFe != "") {
            for line in StrSplit(rawFe, "`n", "`r") {
                eqPos := InStr(line, "=")
                if !eqPos
                    continue
                proc := ZoneDimming._NormalizeProcName(SubStr(line, 1, eqPos - 1))
                val  := Trim(SubStr(line, eqPos + 1))
                if (proc != "" && IsInteger(val))
                    feathers[proc] := Max(-200, Min(200, Integer(val)))
            }
        }
        ZoneDimming.BrowserFeathers := feathers
    }

    static SaveConfig() {
        ini := ZoneDimming._GetConfigPath()
        IniWrite(ZoneDimming.MonitorAwareEnabled ? 1 : 0, ini, "BrowserDimming", "MonitorAwareEnabled")
        IniWrite(ZoneDimming.PerBrowserHeightEnabled ? 1 : 0, ini, "BrowserDimming", "PerBrowserHeightEnabled")

        ; Rewrite PerBrowserHeights section cleanly so deleted entries are removed
        try IniDelete(ini, "PerBrowserHeights")
        for proc, px in ZoneDimming.BrowserHeights {
            IniWrite(px, ini, "PerBrowserHeights", proc)
        }
        IniWrite(ZoneDimming.GlobalFeather, ini, "BrowserDimming", "Feather")
        IniWrite(ZoneDimming.MonitorMask, ini, "BrowserDimming", "MonitorMask")
        try IniDelete(ini, "PerBrowserFeathers")
        for proc, fe in ZoneDimming.BrowserFeathers {
            IniWrite(fe, ini, "PerBrowserFeathers", proc)
        }
    }

    ; =========================================================================
    ; 2. Runtime Evaluation (Monitor-Aware Check + Per-Browser Height Lookup)
    ; =========================================================================
 static GetWindowMonitorIndex(hwnd) {
        hMon := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr") ; MONITOR_DEFAULTTONEAREST
        if !hMon
            return MonitorGetPrimary()

        count := MonitorGetCount()
        Loop count {
            MonitorGet(A_Index, &l, &t, &r, &b)
            rc := Buffer(16, 0)
            NumPut("Int", l, rc, 0), NumPut("Int", t, rc, 4)
            NumPut("Int", r, rc, 8), NumPut("Int", b, rc, 12)
            if (DllCall("MonitorFromRect", "Ptr", rc.Ptr, "UInt", 0, "Ptr") = hMon)
                return A_Index
        }
        return MonitorGetPrimary()
    }

    static IsMonitorDimmingEnabled(monIdx) {
        ; 1. Use explicit callback if provided by OLED Engine.ahk
        if (ZoneDimming.MonitorEnabledProvider != "") {
            try return !!ZoneDimming.MonitorEnabledProvider.Call(monIdx)
        }

        ; 2. Direct check against OLED Engine's per-monitor auto-dim state
        global Primary_Auto_Enabled
        try {
            if (monIdx = MonitorGetPrimary()) {
                return IsSet(Primary_Auto_Enabled) ? !!Primary_Auto_Enabled : true
            }
            return !!GetExtraMonSetting(monIdx, "Auto")
        }
        return true
    }

    ; Live preview: while the settings hold unapplied edits, the runtime uses those edits right away
    ; (no Apply needed). Cancel / X discards them and the saved values are used again.
    static _EffMonitorAware() {
        return ZoneDimming._IsDirty ? ZoneDimming._DraftMonitorAware : ZoneDimming.MonitorAwareEnabled
    }

    static _EffPerBrowser() {
        return ZoneDimming._IsDirty ? ZoneDimming._DraftPerBrowser : ZoneDimming.PerBrowserHeightEnabled
    }

    static _EffHeights() {
        return ZoneDimming._IsDirty ? ZoneDimming._DraftHeights : ZoneDimming.BrowserHeights
    }

    static _EffMonMask() {
        return ZoneDimming._IsDirty ? ZoneDimming._DraftMonMask : ZoneDimming.MonitorMask
    }

    ; Browser dimming as a whole: is a browser window on monitor monIdx allowed to get its toolbar dimmed?
    static BrowserMonitorAllowed(monIdx) {
        mask := ZoneDimming._EffMonMask()
        if (mask = 0 || monIdx <= 0) {
            return true
        }
        if (mask & (1 << (monIdx - 1))) {
            return true
        }
        Loop MonitorGetCount() {
            if (mask & (1 << (A_Index - 1))) {
                return false        ; a chosen monitor exists, and this window is not on it
            }
        }
        return true                 ; none of the chosen monitors exists any more: behave like "All monitors"
    }

    ; Drop-down entries: All monitors, each monitor, and (up to 4 monitors) every combination of several
    static _BuildMonChoices() {
        n := MonitorGetCount()
        prim := MonitorGetPrimary()
        items := ["All monitors"]
        masks := [0]
        Loop n {
            items.Push("Monitor " A_Index (A_Index = prim ? " (primary)" : ""))
            masks.Push(1 << (A_Index - 1))
        }
        if (n >= 3 && n <= 4) {
            Loop n - 2 {
                size := A_Index + 1
                Loop (1 << n) - 1 {
                    m := A_Index
                    bits := 0
                    names := ""
                    Loop n {
                        if (m & (1 << (A_Index - 1))) {
                            bits += 1
                            names .= (names = "" ? "" : " + ") A_Index
                        }
                    }
                    if (bits = size) {
                        items.Push("Monitors " names)
                        masks.Push(m)
                    }
                }
            }
        }
        ZoneDimming._MonChoices := masks
        return items
    }

    static _OnMonChanged(*) {
        c := ZoneDimming._Controls
        if (!IsObject(c) || !c.Has("DdlMon")) {
            return
        }
        i := c["DdlMon"].Value
        if (i < 1 || i > ZoneDimming._MonChoices.Length) {
            return
        }
        ZoneDimming._DraftMonMask := ZoneDimming._MonChoices[i]
        ZoneDimming._MarkDirty()
    }

    static _EffFeather() {
        return ZoneDimming._IsDirty ? ZoneDimming._DraftFeather : ZoneDimming.GlobalFeather
    }

    static _EffFeathers() {
        return ZoneDimming._IsDirty ? ZoneDimming._DraftFeathers : ZoneDimming.BrowserFeathers
    }

    ; Feather (px at 100% scaling) of the toolbar overlay's bottom edge for this browser: its own table value when
    ; per-browser settings are on and it has a row, otherwise the default feather
    static ResolveFeather(procName) {
        if ZoneDimming._EffPerBrowser() {
            key := ZoneDimming._NormalizeProcName(procName)
            fe := ZoneDimming._EffFeathers()
            if (key != "" && fe.Has(key))
                return fe[key]
        }
        return ZoneDimming._EffFeather()
    }

    static ResolveToolbarHeight(procName, globalDefaultHeight) {
        if !ZoneDimming._EffPerBrowser()
            return globalDefaultHeight

        heights := ZoneDimming._EffHeights()
        key := ZoneDimming._NormalizeProcName(procName)
        if (key != "" && heights.Has(key))
            return heights[key]

        return globalDefaultHeight
    }

    ; Main runtime query called by the browser toolbar overlay loop
    static EvaluateBrowserWindow(hwnd, procName, globalDefaultHeight) {
        monIdx := ZoneDimming.GetWindowMonitorIndex(hwnd)
        if (ZoneDimming._EffMonitorAware() && !ZoneDimming.IsMonitorDimmingEnabled(monIdx)) {
            return { allowed: false, height: globalDefaultHeight, monitor: monIdx }
        }
        resolvedHeight := ZoneDimming.ResolveToolbarHeight(procName, globalDefaultHeight)
        return { allowed: true, height: resolvedHeight, monitor: monIdx }
    }

    ; =========================================================================
    ; 3. Settings GUI Controls (Browser Tab) & Apply / Cancel Lifecycle
    ; =========================================================================
    static BuildBrowserTabUI(guiObj, tabCtrl, tabIndex, x, y, w := 460) {
        ZoneDimming.DiscardDraft()
        ZoneDimming._Controls := Map()

        tabCtrl.UseTab(tabIndex)

  global UI_Dark_Mode
        dark := IsSet(UI_Dark_Mode) ? UI_Dark_Mode : true

        boxH := 152
        try {
            tabCtrl.GetPos(&tabX, &tabY, &tabW, &tabH)
            if (tabH > 0) {
                boxH := Max(152, (tabY + tabH - 12) - y)
            }
        }
        ; Compact, evenly spaced layout: monitor scope on top, a gap, then the per-browser options and a smaller table.
        lvH  := Max(54, Min(96, boxH - 156))
        boxH := 156 + lvH

        grp := AddSectionBox(guiObj, x, y, w, boxH, "Monitor Scope && Per-Browser Toolbar Heights && Feather", dark)
        ZoneDimming._Controls["Group"] := grp

      cbMonAware := guiObj.AddCheckBox(Format("x{} y{} w{}", x + 14, y + 21, w - 28), "Only dim browser toolbar on monitors with dimming enabled")
        cbMonAware.Value := ZoneDimming._DraftMonitorAware
        cbMonAware.OnEvent("Click", (*) => ZoneDimming._OnToggleChanged())
        ZoneDimming._Controls["MonitorAware"] := cbMonAware

        cbPerBrowser := guiObj.AddCheckBox(Format("x{} y{} w{}", x + 14, y + 52, w - 28), "Enable custom toolbar height per browser (overrides global height)")
        cbPerBrowser.Value := ZoneDimming._DraftPerBrowser
        cbPerBrowser.OnEvent("Click", (*) => ZoneDimming._OnToggleChanged())
        ZoneDimming._Controls["PerBrowser"] := cbPerBrowser

        ; row 3: default feather of the toolbar overlay's bottom edge (+ outward below the strip, - inward) and the monitor scope
        lblFeG := guiObj.AddText(Format("x{} y{} w100 +0x100", x + 14, y + 83), "Default feather")
        ZoneDimming._Controls["LblFeG"] := lblFeG
        edFeG := guiObj.AddEdit(Format("x{} y{} w54", x + 116, y + 80), ZoneDimming._DraftFeather)
        udFeG := guiObj.AddUpDown("+0x80 Range-200-200", ZoneDimming._DraftFeather)
        ZoneDimming._Controls["EdFeG"] := edFeG
        ZoneDimming._Controls["UdFeG"] := udFeG
        edFeG.OnEvent("Change", (*) => ZoneDimming._OnGlobalFeather())

        lblMon := guiObj.AddText(Format("x{} y{} w52 +0x100", x + 182, y + 83), "Show on")
        monItems := ZoneDimming._BuildMonChoices()
        ddlMon := guiObj.AddDropDownList(Format("x{} y{} w{} r10", x + 236, y + 79, w - 28 - 222), monItems)
        pick := 1
        for mi, mk in ZoneDimming._MonChoices {
            if (mk = ZoneDimming._DraftMonMask) {
                pick := mi
            }
        }
        ddlMon.Value := pick
        ddlMon.OnEvent("Change", (*) => ZoneDimming._OnMonChanged())
        ZoneDimming._Controls["LblMon"] := lblMon
        ZoneDimming._Controls["DdlMon"] := ddlMon

        ; row 4: per-browser table editor. Edits to Height / Feather change the row of the browser in the box straight away.
        rowY := y + 110
        lblProc := guiObj.AddText(Format("x{} y{} w46 +0x100", x + 14, rowY + 3), "Browser:")
        ZoneDimming._Controls["LblProc"] := lblProc

        presets := []
        for b in ZoneDimming.KnownBrowsers
            presets.Push(b[2])
        cmbProc := guiObj.AddComboBox(Format("x{} y{} w100 r12", x + 60, rowY), presets)
        try SendMessage(0x0160, 170, 0, cmbProc.Hwnd)   ; CB_SETDROPPEDWIDTH: wider list so long names fit
        cmbProc.Text := "Brave"
        ZoneDimming._Controls["CmbProc"] := cmbProc
        cmbProc.OnEvent("Change", (*) => ZoneDimming._OnProcTyped())

        lblPx := guiObj.AddText(Format("x{} y{} w40 +0x100", x + 164, rowY + 3), "Height")
        ZoneDimming._Controls["LblPx"] := lblPx

        edPx := guiObj.AddEdit(Format("x{} y{} w50 Number", x + 206, rowY), "80")
        udPx := guiObj.AddUpDown("Range20-400", 80)
        ZoneDimming._Controls["EdPx"] := edPx
        ZoneDimming._Controls["UdPx"] := udPx
        edPx.OnEvent("Change", (*) => ZoneDimming._OnRowEdit())

        lblFe := guiObj.AddText(Format("x{} y{} w46 +0x100", x + 260, rowY + 3), "Feather")
        ZoneDimming._Controls["LblFe"] := lblFe
        edFe := guiObj.AddEdit(Format("x{} y{} w50", x + 308, rowY), "0")
        udFe := guiObj.AddUpDown("+0x80 Range-200-200", 0)
        ZoneDimming._Controls["EdFe"] := edFe
        ZoneDimming._Controls["UdFe"] := udFe
        edFe.OnEvent("Change", (*) => ZoneDimming._OnRowEdit())

        btnSet := guiObj.AddButton(Format("x{} y{} w38 h23", x + 364, rowY - 1), "Set")
        btnSet.OnEvent("Click", (*) => ZoneDimming._OnAddOrUpdateOverride())
        ZoneDimming._Controls["BtnSet"] := btnSet

        btnDel := guiObj.AddButton(Format("x{} y{} w40 h23", x + 406, rowY - 1), "Del")
        btnDel.OnEvent("Click", (*) => ZoneDimming._OnRemoveOverride())
        ZoneDimming._Controls["BtnDel"] := btnDel

   lv := guiObj.AddListView(Format("x{} y{} w{} h{} -Multi -HScroll Grid", x + 14, rowY + 32, w - 28, lvH), ["Browser Process", "Toolbar Height (px)", "Feather (px)"])
        ZoneDimming._FitCols(lv)
        ZoneDimming._HookTable()
        lv.OnEvent("Click", (ctrl, row) => ZoneDimming._OnListRowSelect(ctrl, row))
        lv.OnEvent("DoubleClick", (*) => ZoneDimming._OnRemoveOverride())
        ZoneDimming._Controls["ListView"] := lv

        for ctrl in [cbMonAware, cbPerBrowser, lblFeG, edFeG, lblMon, ddlMon, lblProc, cmbProc, lblPx, edPx, udPx, lblFe, edFe, udFe, btnSet, btnDel, lv] {
            StyleControlTheme(ctrl, dark)
        }
        try PostMessage(0x0142, 0, -1, cmbProc.Hwnd) ; CB_SETEDITSEL: clear red text selection highlight
        try {
            RegisterTip(edFeG, "Feather of the toolbar dim's bottom edge for every browser. Positive: the dim fades out below the toolbar. Negative: the toolbar's own bottom edge fades out. 0 = sharp edge.")
            RegisterTip(ddlMon, "Browser dimming as a whole: only browser windows on the chosen monitor(s) get their toolbar dimmed. Windows on other monitors are left alone.")
            RegisterTip(edFe, "Feather for the browser in the box (overrides the default feather). If that browser is already in the table, changes apply to its row right away. Otherwise press Set to add it.")
            RegisterTip(edPx, "Toolbar height for the browser in the box. If that browser is already in the table, changes apply to its row right away. Otherwise press Set to add it.")
            RegisterTip(btnSet, "Adds the browser in the box to the table with this height and feather, or updates it if it is already there.")
            RegisterTip(btnDel, "Removes the selected row (or double-click a row).")
        }

        tabCtrl.UseTab()

        ZoneDimming._PopulateListView()
        ZoneDimming.SyncUiState()
        ZoneDimming.ApplyTheme()
    }

static SyncUiState() {
        c := ZoneDimming._Controls
        if !c.Has("PerBrowser")
            return

        enabled := !!c["PerBrowser"].Value
        for key in ["LblProc", "CmbProc", "LblPx", "EdPx", "UdPx", "LblFe", "EdFe", "UdFe", "BtnSet", "BtnDel"] {
            if c.Has(key) {
                c[key].Enabled := enabled
            }
        }

        if c.Has("ListView") {
            ; Keep Win32 WS_DISABLED off so SysListView32 preserves its dark background instead of turning light grey
            c["ListView"].Enabled := true
            if !enabled {
                try c["ListView"].Modify(0, "-Select -Focus")
            }
        }

        if c.Has("BtnDel") && c.Has("ListView") {
            c["BtnDel"].Enabled := enabled && (c["ListView"].GetNext(0) > 0)
        }
        ZoneDimming.ApplyTheme()

        if c.Has("CmbProc") {
            try PostMessage(0x0142, 0, -1, c["CmbProc"].Hwnd)
        }
        for key in ["LblProc", "CmbProc", "LblPx", "EdPx", "UdPx", "LblFe", "EdFe", "UdFe", "BtnSet", "BtnDel", "ListView"] {
            if c.Has(key) {
                try c[key].Redraw()
            }
        }
    }

static ApplyTheme() {
        global UI_Dark_Mode, ThemeTextRgb, ThemeSurfaceRgb
        c := ZoneDimming._Controls
        if !c.Has("ListView")
            return

        dark    := IsSet(UI_Dark_Mode) ? UI_Dark_Mode : true
        enabled := !!c["PerBrowser"].Value

        lv := c["ListView"]
        StyleControlTheme(lv, dark)

        if !enabled {
            ; keeps its normal colours, only a little darker (and not clickable, see _TableMsg): never grey or white
            try lv.Opt("c" Format("{:06X}", ZoneDimming._Scale(ThemeTextRgb, 0.72)) " Background" Format("{:06X}", ZoneDimming._Scale(ThemeSurfaceRgb, 0.80)))
        }
        try lv.Redraw()

        txtHex := enabled ? (dark ? "EAEAF2" : "111111") : (dark ? "686B82" : "8C8C96")
        for key in ["LblProc", "LblPx", "LblFe"] {
            if c.Has(key) {
                c[key].SetFont("c" txtHex)
                try c[key].Redraw()
            }
        }
    }
    static _PopulateListView() {
        c := ZoneDimming._Controls
        if !c.Has("ListView")
            return

        lv := c["ListView"]
        lv.Delete()
        for proc, px in ZoneDimming._DraftHeights {
            lv.Add("", ZoneDimming._BrowserLabel(proc), px, ZoneDimming._DraftFeathers.Has(proc) ? ZoneDimming._DraftFeathers[proc] : 0)
        }
        ZoneDimming._FitCols(lv)
    }

    ; Sizes the columns to the visible width (minus the vertical scrollbar): the table never needs a horizontal scrollbar
    static _FitCols(lv) {
        rc := Buffer(16, 0)
        DllCall("GetClientRect", "Ptr", lv.Hwnd, "Ptr", rc)
        usable := NumGet(rc, 8, "Int") - DllCall("GetSystemMetrics", "Int", 2, "Int") - 2
        if (usable < 120) {
            usable := 120
        }
        w1 := Floor(usable * 0.42)
        w2 := Floor(usable * 0.30)
        lv.ModifyCol(1, w1)
        lv.ModifyCol(2, w2)
        lv.ModifyCol(3, Max(20, usable - w1 - w2))
        try DllCall("user32\ShowScrollBar", "Ptr", lv.Hwnd, "Int", 0, "Int", 0)    ; SB_HORZ off
    }

    static _Scale(rgb, k) {
        r := Min(255, Round(((rgb >> 16) & 0xFF) * k))
        g := Min(255, Round(((rgb >> 8) & 0xFF) * k))
        b := Min(255, Round((rgb & 0xFF) * k))
        return (r << 16) | (g << 8) | b
    }

    ; Horizontal scrolling of the table is always blocked; with per-browser settings off, clicks and keys on it are blocked too
    static _HookTable() {
        if ZoneDimming._MsgHooked {
            return
        }
        ZoneDimming._MsgHooked := true
        fn := ObjBindMethod(ZoneDimming, "_TableMsg")
        for m in [0x114, 0x20E, 0x100, 0x101, 0x102, 0x104, 0x105, 0x201, 0x202, 0x203, 0x204, 0x205, 0x206] {
            OnMessage(m, fn, -1)
        }
    }

    static _TableMsg(wParam, lParam, msg, hwnd) {
        try {
            c := ZoneDimming._Controls
            if (!IsObject(c) || !c.Has("ListView") || hwnd != c["ListView"].Hwnd) {
                return
            }
            if (msg = 0x114 || msg = 0x20E) {
                return 0
            }
            if !ZoneDimming._DraftPerBrowser {
                return 0
            }
        }
    }

    static _OnGlobalFeather(*) {
        c := ZoneDimming._Controls
        if (!IsObject(c) || !c.Has("EdFeG")) {
            return
        }
        v := Trim(c["EdFeG"].Value)
        if !IsInteger(v) {
            return
        }
        v := Max(-200, Min(200, Integer(v)))
        if (v = ZoneDimming._DraftFeather) {
            return
        }
        ZoneDimming._DraftFeather := v
        ZoneDimming._MarkDirty()
    }

static _OnToggleChanged(*) {
        c := ZoneDimming._Controls
        if !IsObject(c) {
            return
        }
        if c.Has("MonitorAware") && IsObject(c["MonitorAware"]) {
            ZoneDimming._DraftMonitorAware := !!c["MonitorAware"].Value
        }
        if c.Has("PerBrowser") && IsObject(c["PerBrowser"]) {
            ZoneDimming._DraftPerBrowser := !!c["PerBrowser"].Value
        }
        ZoneDimming.SyncUiState()
        ZoneDimming._MarkDirty()
    }

    ; Row of a browser in the table (0 = not in the table)
    static _RowOf(proc) {
        c := ZoneDimming._Controls
        if !c.Has("ListView") {
            return 0
        }
        lv := c["ListView"]
        Loop lv.GetCount() {
            if (ZoneDimming._NormalizeProcName(lv.GetText(A_Index, 1)) = proc) {
                return A_Index
            }
        }
        return 0
    }

    ; Height / Feather edited while the browser in the box already has a row: update that row (and the live preview) at once
    static _OnRowEdit(*) {
        c := ZoneDimming._Controls
        if (!IsObject(c) || !c.Has("CmbProc") || !ZoneDimming._DraftPerBrowser || ZoneDimming._Loading) {
            return
        }
        proc := ZoneDimming._NormalizeProcName(c["CmbProc"].Text)
        if (proc = "" || !ZoneDimming._DraftHeights.Has(proc)) {
            return
        }
        changed := false
        rawPx := Trim(c["EdPx"].Value)
        if IsInteger(rawPx) {
            px := Max(20, Min(400, Integer(rawPx)))
            if (ZoneDimming._DraftHeights[proc] != px) {
                ZoneDimming._DraftHeights[proc] := px
                changed := true
            }
        }
        rawFe := Trim(c["EdFe"].Value)
        if IsInteger(rawFe) {
            fe := Max(-200, Min(200, Integer(rawFe)))
            if (!ZoneDimming._DraftFeathers.Has(proc) || ZoneDimming._DraftFeathers[proc] != fe) {
                ZoneDimming._DraftFeathers[proc] := fe
                changed := true
            }
        }
        if !changed {
            return
        }
        row := ZoneDimming._RowOf(proc)
        if (row > 0) {
            try c["ListView"].Modify(row, "", ZoneDimming._BrowserLabel(proc), ZoneDimming._DraftHeights[proc], ZoneDimming._DraftFeathers.Has(proc) ? ZoneDimming._DraftFeathers[proc] : 0)
        }
        ZoneDimming._MarkDirty()
    }

    ; Typing / choosing a browser that is already in the table loads its values into the boxes
    static _OnProcTyped(*) {
        c := ZoneDimming._Controls
        if (!IsObject(c) || !c.Has("CmbProc")) {
            return
        }
        proc := ZoneDimming._NormalizeProcName(c["CmbProc"].Text)
        was := ZoneDimming._Loading
        ZoneDimming._Loading := true
        try {
            if (proc != "" && ZoneDimming._DraftHeights.Has(proc)) {
                c["EdPx"].Value := ZoneDimming._DraftHeights[proc]
                c["EdFe"].Value := ZoneDimming._DraftFeathers.Has(proc) ? ZoneDimming._DraftFeathers[proc] : 0
            } else if (ZoneDimming._SuggestedHeight(proc) > 0) {
                c["EdPx"].Value := ZoneDimming._SuggestedHeight(proc)
                c["EdFe"].Value := 0
            }
        } finally {
            ZoneDimming._Loading := was
        }
    }

    static _OnListRowSelect(lv, rowNum) {
        if !ZoneDimming._DraftPerBrowser {
            try lv.Modify(0, "-Select -Focus")
            return
        }
        if (rowNum <= 0) {
            ZoneDimming.SyncUiState()
            return
        }
        c := ZoneDimming._Controls
        was := ZoneDimming._Loading
        ZoneDimming._Loading := true
        try {
            c["CmbProc"].Text := ZoneDimming._BrowserName(ZoneDimming._NormalizeProcName(lv.GetText(rowNum, 1)))
            c["EdPx"].Value   := lv.GetText(rowNum, 2)
            c["EdFe"].Value   := lv.GetText(rowNum, 3)
        } finally {
            ZoneDimming._Loading := was
        }
        ZoneDimming.SyncUiState()
    }

    static _OnAddOrUpdateOverride(*) {
        c := ZoneDimming._Controls
        proc := ZoneDimming._NormalizeProcName(c["CmbProc"].Text)
        if (proc = "")
            return

        rawPx := Trim(c["EdPx"].Value)
        px := IsInteger(rawPx) ? Integer(rawPx) : 80
        px := Max(20, Min(400, px))
        c["EdPx"].Value := px

        rawFe := Trim(c["EdFe"].Value)
        fe := IsInteger(rawFe) ? Max(-200, Min(200, Integer(rawFe))) : 0
        c["EdFe"].Value := fe

        ZoneDimming._DraftHeights[proc] := px
        ZoneDimming._DraftFeathers[proc] := fe
        ZoneDimming._PopulateListView()
        ZoneDimming.SyncUiState()
        ZoneDimming._MarkDirty()
    }

  static _OnRemoveOverride(*) {
        if !ZoneDimming._DraftPerBrowser
            return
        c := ZoneDimming._Controls
        lv := c["ListView"]
        row := lv.GetNext(0)
        if (row <= 0)
            return

        proc := ZoneDimming._NormalizeProcName(lv.GetText(row, 1))
        if ZoneDimming._DraftHeights.Has(proc) {
            ZoneDimming._DraftHeights.Delete(proc)
        }
        if ZoneDimming._DraftFeathers.Has(proc) {
            ZoneDimming._DraftFeathers.Delete(proc)
        }
        ZoneDimming._PopulateListView()
        ZoneDimming.SyncUiState()
        ZoneDimming._MarkDirty()
    }

    static _MarkDirty() {
        ZoneDimming._IsDirty := true
        if (ZoneDimming.OnDirtyCallback != "") {
            try ZoneDimming.OnDirtyCallback.Call()
        }
    }

    ; Called when user clicks Apply or Save & Close
    static ApplyAndSave() {
        ZoneDimming.MonitorAwareEnabled     := ZoneDimming._DraftMonitorAware
        ZoneDimming.PerBrowserHeightEnabled := ZoneDimming._DraftPerBrowser
        ZoneDimming.BrowserHeights          := ZoneDimming._CloneMap(ZoneDimming._DraftHeights)
        ZoneDimming.GlobalFeather           := ZoneDimming._DraftFeather
        ZoneDimming.MonitorMask             := ZoneDimming._DraftMonMask
        ZoneDimming.BrowserFeathers         := ZoneDimming._CloneMap(ZoneDimming._DraftFeathers)
        ZoneDimming._IsDirty                := false
        ZoneDimming.SaveConfig()

        if (ZoneDimming.OnSettingsAppliedCallback != "") {
            try ZoneDimming.OnSettingsAppliedCallback.Call()
        }
    }

    ; Called when Settings GUI closes via Cancel / X without saving
    static DiscardDraft() {
        ZoneDimming._DraftMonitorAware := ZoneDimming.MonitorAwareEnabled
        ZoneDimming._DraftPerBrowser   := ZoneDimming.PerBrowserHeightEnabled
        ZoneDimming._DraftHeights      := ZoneDimming._CloneMap(ZoneDimming.BrowserHeights)
        ZoneDimming._DraftFeather      := ZoneDimming.GlobalFeather
        ZoneDimming._DraftMonMask      := ZoneDimming.MonitorMask
        ZoneDimming._DraftFeathers     := ZoneDimming._CloneMap(ZoneDimming.BrowserFeathers)
        ZoneDimming._IsDirty           := false
    }
}