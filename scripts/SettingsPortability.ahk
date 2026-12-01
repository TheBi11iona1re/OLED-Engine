#Requires AutoHotkey v2.0
; ==============================================================================
; SettingsPortability.ahk  -  settings export / import (one portable file) and "Reset This Tab"
; Part of OLED Engine; do not run on its own.
; ==============================================================================

; Only these files are exported / imported (stats history is deliberately not included)
PortableFileNames() {
    return ["settings.ini", "OLED Engine.presets.ini", "AutomationConfig.ini", "panel_zones.ini", "zone_dimming.ini"]
}

; Values that belong to THIS PC: an import keeps the local value
PortableLocalKeys() {
    return [["settings.ini", "General", "DebugLogPath"]
          , ["AutomationConfig.ini", "Paths", "NpiExe"]
          , ["AutomationConfig.ini", "Paths", "NipOff"]
          , ["AutomationConfig.ini", "Paths", "NipOn"]
          , ["AutomationConfig.ini", "State", "LastGsyncState"]]
}

ExportSettings() {
    global ConfigDir, SettingsApplyBtn, SettingsGui, APP_VERSION
    if IsObject(SettingsGui) {
        SettingsGui.Opt("+OwnDialogs")
    }
    if (IsObject(SettingsApplyBtn) && SettingsApplyBtn.Enabled) {
        if (MsgBox("You have changes that are not applied yet. They will NOT be in the export.`n`nExport the last applied settings?", "Export settings", "YesNo Icon?") != "Yes") {
            return
        }
    }
    dest := FileSelect("S16", A_Desktop "\OLED Engine settings.oesettings", "Export settings", "OLED Engine settings (*.oesettings)")
    if (dest = "") {
        return
    }
    if !RegExMatch(dest, "i)\.oesettings$") {
        dest .= ".oesettings"
    }
    try {
        SaveSettingsToIni()
        SavePresetsToIni()
        out := "; OLED Engine settings export v1 (app " APP_VERSION ")`n"
        count := 0
        for name in PortableFileNames() {
            src := ConfigDir "\" name
            if !FileExist(src) {
                continue
            }
            text := (name = "OLED Engine.presets.ini") ? FileRead(src, "UTF-8") : FileRead(src)
            out .= "@@FILE " name "`n" RTrim(StrReplace(text, "`r", ""), "`n") "`n"
            count += 1
        }
        f := FileOpen(dest, "w", "UTF-8")
        f.Write(out)
        f.Close()
        MsgBox("Settings exported to:`n" dest, "Export settings", "Iconi")
    } catch as err {
        MsgBox("Export failed:`n" err.Message, "Export settings", "Icon!")
    }
}

; Returns Map(file name -> text). Unknown file names are ignored.
ParseSettingsPackage(text) {
    files := Map()
    allowed := Map()
    allowed.CaseSense := "Off"
    for name in PortableFileNames() {
        allowed[name] := name
    }
    lines := StrSplit(StrReplace(text, "`r", ""), "`n")
    if (lines.Length = 0 || !InStr(lines[1], "OLED Engine settings export v1")) {
        return files
    }
    cur := ""
    for line in lines {
        if (SubStr(line, 1, 7) = "@@FILE ") {
            name := Trim(SubStr(line, 8))
            cur := allowed.Has(name) ? allowed[name] : ""
            if (cur != "") {
                files[cur] := ""
            }
        } else if (cur != "") {
            ; Settings values are later written into the script, so quotes and backticks are removed
            if (cur = "settings.ini") {
                line := StrReplace(StrReplace(line, '"', ""), "``", "")
                if RegExMatch(line, "^[^=\[]+=") {
                    line := StrReplace(line, ";", "")
                }
            }
            files[cur] .= line "`r`n"
        }
    }
    return files
}

ImportSettings() {
    global ConfigDir, IniPath, SettingsGui, Run_As_Admin, Never_Dim_On_Share
    if IsObject(SettingsGui) {
        SettingsGui.Opt("+OwnDialogs")
    }
    picked := FileSelect(1, A_Desktop, "Import settings", "OLED Engine settings (*.oesettings)")
    if (picked = "") {
        return
    }
    try {
        files := ParseSettingsPackage(FileRead(picked, "UTF-8"))
    } catch as err {
        MsgBox("That file could not be read:`n" err.Message, "Import settings", "Icon!")
        return
    }
    if !files.Has("settings.ini") {
        MsgBox("That is not a valid OLED Engine settings file.", "Import settings", "Icon!")
        return
    }
    ask := "Import settings from:`n" picked "`n`nThis replaces your settings, presets, zones and automation lists, then reloads OLED Engine."
        . "`nPaths specific to this PC are kept. A safety backup is made first."
    if (MsgBox(ask, "Import settings", "YesNo Icon? Default2") != "Yes") {
        return
    }
    ; Nothing pending may overwrite the imported files
    CloseSettingsGui()
    SetTimer(SaveSettingsDeferred, 0)
    SetTimer(SavePresetsToIni, 0)
    if (BackupSettingsNow(true, " (before import)") = "") {
        return
    }
    keep := []
    for k in PortableLocalKeys() {
        path := ConfigDir "\" k[1]
        keep.Push({ path: path, sec: k[2], key: k[3], val: IniRead(path, k[2], k[3], "") })
    }
    localAdmin := Run_As_Admin
    try {
        for name, text in files {
            f := FileOpen(ConfigDir "\" name, "w", (name = "OLED Engine.presets.ini") ? "UTF-8" : "UTF-16")
            f.Write(text)
            f.Close()
        }
        for item in keep {
            if files.Has(RegExReplace(item.path, ".*\\")) {
                IniWrite(item.val, item.path, item.sec, item.key)
            }
        }
        ; Load everything into memory, so the script lines and the exit handlers match the imported files
        LoadPresetsFromIni()
        Run_As_Admin := localAdmin
        SavePresetsToIni()
        LoadAutomationConfig()
        SyncDraftFromConfig()
        PanelZones.Load()
        PanelZones.DiscardDraft()
        ZoneDimming.LoadConfig()
        ZoneDimming.DiscardDraft()
        TaskbarDimming.LoadSettings()
        Never_Dim_On_Share := (IniRead(IniPath, "NeverDim", "OnShare", "1") != "0")
        LoadSettingsFromIni()
        LoadAppSettingsFromIni(true)
        SaveSettingsToScript()
    } catch as err {
        MsgBox("Import failed part-way:`n" err.Message "`n`nUse Restore Backup and pick the folder marked 'before import'.", "Import settings", "Icon!")
        return
    }
    Reload()
}

; ------------------------------------------------------------------------------
; Reset This Tab: changes the controls only; Apply saves, Cancel discards
; ------------------------------------------------------------------------------
TabResetStore() {
    static m := Map()    ; tab index -> {name, fn}
    return m
}

UpdateResetTabButton(btn, tabIdx) {
    btn.Visible := TabResetStore().Has(tabIdx)
}

ResetCurrentTab(tabIdx) {
    global SettingsGui
    m := TabResetStore()
    if !m.Has(tabIdx) {
        return
    }
    item := m[tabIdx]
    SettingsGui.Opt("+OwnDialogs")
    if (MsgBox("Reset the " item.name " tab to its defaults?`n`n" item.note "`n`nNothing is saved until you click Apply.", "Reset This Tab", "YesNo Icon? Default2") != "Yes") {
        return
    }
    item.fn.Call()
    MarkSettingsDirty()
}

SetCtl(ctrl, val) {
    ctrl.Value := val
    ctrl.Redraw()
}

ResetGeneralTab(ui) {
    global trayDraftRef, trayRefreshFn, Default_Media_Player_Processes, Default_Browser_Processes
    SetCtl(ui.startWin, 1)
    SetCtl(ui.startMin, 1)
    SetCtl(ui.share, 1)
    ui.comp.Value := ""
    ui.excluded.Value := ""
    ui.players.Value := JoinArray(Default_Media_Player_Processes, ", ")
    ui.browsers.Value := JoinArray(Default_Browser_Processes, ", ")
    trayDraftRef.Length := 0
    for item in GetDefaultTrayItems() {
        trayDraftRef.Push(item)
    }
    trayRefreshFn.Call(0)
}

ResetCareTab(ui) {
    SetCtl(ui.deskHide, 1)
    SetCtl(ui.cursorHide, 0)
    ui.deskIdle.Value := 5
    SetCtl(ui.remind, 1)
    ui.days.Value := 7
    ui.hours.Value := 0
    ui.mins.Value := 0
    ui.style.Text := "Popup"
    ui.popupSound.Text := "Calm Rise"
    ui.popupMon.Value := MonitorGetPrimary()
    SetCtl(ui.dimChk, 0)
    SetCtl(ui.wakeChk, 0)
    ui.dimSound.Text := "Gentle Bell"
    ui.wakeSound.Text := "Calm Rise"
    SetCtl(ui.volume, 1)
    ui.volumeTxt.Text := "2 / 4"
    ui.syncDesk.Call()
    ui.syncRemind.Call()
    tb := TaskbarDimming.Ui
    if IsObject(tb) {
        SetCtl(tb.chk, 0)
        SetCtl(tb.auto, 0)
        tb.sty.Value := 1
        SetCtl(tb.sld, 60)
        tb.pct.Text := "60%"
        tb.ddl.Value := 1
        SetControlsEnabled([tb.sty, tb.lbl, tb.sld, tb.pct, tb.lblM, tb.ddl], false)
        TaskbarDimming.Preview()
    }
}

ResetZonesTab() {
    ctl := PanelZones._Ctl
    PanelZones._DEnabled := false
    PanelZones._DDim := 100
    PanelZones._DFade := 300
    SetCtl(ctl["chkOn"], 0)
    SetCtl(ctl["sldDim"], 100)
    ctl["txtDim"].Text := "100%"
    SetCtl(ctl["sldFade"], 300)
    ctl["txtFade"].Text := 300
    PanelZones._StopPreview()
    PanelZones._ApplyEnabled()
}

ResetAutomationTab() {
    global AutoUI, DraftCfg
    DraftCfg["Enabled"] := 0
    DraftCfg["GsyncEnabled"] := 0
    DraftCfg["ExitDelaySec"] := 6
    SetCtl(AutoUI["ChkEnabled"], 0)
    SetCtl(AutoUI["ChkGsync"], 0)
    AutoUI["UdDelay"].Value := 6
    UpdateAutomationControlsState()
    MarkAutomationDirty()
}
