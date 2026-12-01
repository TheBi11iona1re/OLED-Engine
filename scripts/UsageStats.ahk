#Requires AutoHotkey v2.0
; ==============================================================================
; UsageStats.ahk  -  daily usage history, Weekly Report window and CSV export for OLED Engine
;
;  LOW OVERHEAD BY DESIGN
;   - No timer of its own. TickOledCare (OledCare.ahk, already running once a second) calls UsageStats.Tick();
;     that only adds a few numbers in memory.
;   - The numbers are written to config\usage_history.ini by SaveOledCareState (the existing 5-minute save, exit, resets,
;     Mark Pixel Refreshed). Only today's section is written (about 7 small INI writes every 5 minutes).
;   - The report and the CSV export are built only when you click their buttons (Settings > Stats > Weekly Report).
;   - The Reset buttons on the Stats tab do NOT touch this history.
;
;  FILE FORMAT (config\usage_history.ini), one section per day [YYYYMMDD]:
;     Mon<N>=active,idleDim,manualDim,blackout,triggers,wakes,longestActive     (ms / counts, per monitor N)
;     Refreshes=<count>   RefreshMs=<sum of the active-time counter at each refresh>
;     [Meta] LastRefresh=<YYYYMMDDHH24MISS>
;
;  The Charts window (Weekly Report > Charts...) draws bars from the same history; its live view only reads today's in-memory numbers every 2 s while it is open.
;
;  Hooked into OLED Engine with: #Include, UsageStats.Tick / BreakStreaks (TickOledCare), UsageStats.Flush (SaveOledCareState),
;  UsageStats.OnRefresh (MarkPixelRefreshed) and the "Weekly Report && Export" box on the Stats tab.
; ==============================================================================

class UsageStats {
    ; ---- today's numbers (memory) ----
    static _Day      := ""
    static _Mons     := Map()    ; monitor index -> { act, idle, man, blk, trig, wake, lng, cur, was }
    static _Ref      := 0
    static _RefMs    := 0
    static _Dirty    := false
    static _Ready    := false
    static _KeepDays := 730

    ; ---- report window ----
    static _Gui     := ""
    static _Ctl     := Map()
    static _Cache   := ""
    static _MonList := []
    static _CurS    := ""
    static _CurE    := ""
    static _Lines   := []
    static _TipFn   := ""
    static _TipCol  := 0
    static _HeadTips := [
        "Date`nThe calendar day of this row. Days with no recorded usage show dashes.",
        "Active`nTime the screen was on and NOT dimmed or blacked out (normal use).`nThis is the time that counts toward the pixel-refresh timer.",
        "Idle dim`nTime the screen was dimmed automatically because you were idle.",
        "Manual dim`nTime the screen was dimmed by hand (hotkey, tray menu or button).",
        "Blackout`nTime spent in manual blackout (screen fully covered).",
        "Dim %`nShare of the recorded time spent dimmed or blacked out:`n(Idle dim + Manual + Blackout) / total time. Higher = more burn-in protection.",
        "Triggers`nHow many times a dim or blackout started that day`n(each time the screen went from normal to dimmed / blacked out).",
        "Wakes`nHow many times the screen returned to normal after being dimmed or blacked out.",
        "Longest active stretch`nThe longest unbroken run of active time that day. Locking or sleeping the PC ends a stretch."
    ]
    static _ExpLabels := ["Today", "Last 7 days", "Last 14 days (2 weeks)", "Last 30 days (1 month)", "Last 90 days", "This month", "Last month", "This year", "All recorded"]
    static _ExpKeys   := ["today", "7", "14", "30", "90", "thismonth", "lastmonth", "thisyear", "all"]

    ; =========================================================================
    ; 1. Recording (called from the existing 1-second OLED care tick)
    ; =========================================================================
    static _Ini() {
        cfgDir := A_ScriptDir "\config"
        if !DirExist(cfgDir) {
            try DirCreate(cfgDir)
        }
        return cfgDir "\usage_history.ini"
    }

    static _I(v) {
        return IsInteger(v) ? Integer(v) : 0
    }

    static _NewBucket() {
        return { act: 0, idle: 0, man: 0, blk: 0, trig: 0, wake: 0, lng: 0, cur: 0, was: false }
    }

    static _Bucket(mon) {
        m := UsageStats._Mons
        if !m.Has(mon) {
            m[mon] := UsageStats._NewBucket()
        }
        return m[mon]
    }

    static _AddDays(ymd, n) {
        return FormatTime(DateAdd(ymd "000000", n, "Days"), "yyyyMMdd")
    }

    ; Makes sure the in-memory bucket belongs to today (loads what was saved earlier today after a restart,
    ; closes out the previous day at midnight).
    static _Ensure() {
        day := SubStr(A_Now, 1, 8)
        if (UsageStats._Ready && day = UsageStats._Day) {
            return
        }
        firstRun := !UsageStats._Ready
        if UsageStats._Ready {
            UsageStats._Write()
        }
        old := UsageStats._Mons
        UsageStats._Day := day
        UsageStats._Mons := Map()
        for mon, b in old {
            nb := UsageStats._NewBucket()
            nb.was := b.was    ; keep the running state across midnight, so no false trigger / wake is counted
            nb.cur := b.cur
            UsageStats._Mons[mon] := nb
        }
        UsageStats._Ref := 0
        UsageStats._RefMs := 0
        UsageStats._Load(day)
        UsageStats._Ready := true
        UsageStats._Dirty := false
        if firstRun {
            UsageStats._Prune()
        }
    }

    static _Load(day) {
        ini := UsageStats._Ini()
        try {
            Loop 16 {
                i := A_Index
                raw := IniRead(ini, day, "Mon" i, "")
                if (raw = "") {
                    continue
                }
                p := StrSplit(raw, ",")
                if (p.Length < 7) {
                    continue
                }
                b := UsageStats._Bucket(i)
                b.act := UsageStats._I(p[1]), b.idle := UsageStats._I(p[2]), b.man := UsageStats._I(p[3])
                b.blk := UsageStats._I(p[4]), b.trig := UsageStats._I(p[5]), b.wake := UsageStats._I(p[6])
                b.lng := UsageStats._I(p[7])
            }
            UsageStats._Ref := UsageStats._I(IniRead(ini, day, "Refreshes", "0"))
            UsageStats._RefMs := UsageStats._I(IniRead(ini, day, "RefreshMs", "0"))
        }
    }

    static _Write() {
        if !UsageStats._Ready {
            return
        }
        ini := UsageStats._Ini()
        day := UsageStats._Day
        try {
            for mon, b in UsageStats._Mons {
                IniWrite(b.act "," b.idle "," b.man "," b.blk "," b.trig "," b.wake "," b.lng, ini, day, "Mon" mon)
            }
            IniWrite(UsageStats._Ref, ini, day, "Refreshes")
            IniWrite(UsageStats._RefMs, ini, day, "RefreshMs")
        }
        UsageStats._Dirty := false
    }

    ; Old days are dropped (once per start)
    static _Prune() {
        ini := UsageStats._Ini()
        cutoff := UsageStats._AddDays(SubStr(A_Now, 1, 8), -UsageStats._KeepDays)
        names := ""
        try names := IniRead(ini)
        for name in StrSplit(names, "`n", "`r") {
            if (RegExMatch(name, "^\d{8}$") && name < cutoff) {
                try IniDelete(ini, name)
            }
        }
    }

    ; cat: 0 = active, 1 = idle dim / blackout, 2 = manual dim, 3 = manual blackout. delta = ms since the last tick.
    static Tick(mon, cat, delta) {
        UsageStats._Ensure()
        b := UsageStats._Bucket(mon)
        if (cat > 0 && !b.was) {
            b.trig += 1
        } else if (cat = 0 && b.was) {
            b.wake += 1
        }
        b.was := (cat > 0)
        if (cat = 0) {
            b.act += delta
            b.cur += delta
            if (b.cur > b.lng) {
                b.lng := b.cur
            }
        } else {
            b.cur := 0
            if (cat = 1) {
                b.idle += delta
            } else if (cat = 2) {
                b.man += delta
            } else {
                b.blk += delta
            }
        }
        UsageStats._Dirty := true
    }

    ; Screen locked / PC asleep: the "continuous active stretch" ends
    static BreakStreaks() {
        for mon, b in UsageStats._Mons {
            b.cur := 0
        }
    }

    ; Called by MarkPixelRefreshed BEFORE the active-time counter is zeroed
    static OnRefresh(activeMsAtRefresh) {
        UsageStats._Ensure()
        UsageStats._Ref += 1
        UsageStats._RefMs += Max(0, activeMsAtRefresh)
        UsageStats._Dirty := true
        try IniWrite(A_Now, UsageStats._Ini(), "Meta", "LastRefresh")
    }

    ; Called by SaveOledCareState (every 5 min, on exit, on resets)
    static Flush() {
        if (UsageStats._Ready && UsageStats._Dirty) {
            UsageStats._Write()
        }
    }

    ; =========================================================================
    ; 2. Reading history (only when a report / export is requested)
    ; =========================================================================
    static _ReadAll() {
        UsageStats._Ensure()
        UsageStats._Write()    ; today's live numbers go to disk first, so the file is complete
        data := Map()
        ini := UsageStats._Ini()
        names := ""
        try names := IniRead(ini)
        for name in StrSplit(names, "`n", "`r") {
            if !RegExMatch(name, "^\d{8}$") {
                continue
            }
            raw := ""
            try raw := IniRead(ini, name)
            rec := { mons: Map(), ref: 0, refMs: 0 }
            for line in StrSplit(raw, "`n", "`r") {
                eq := InStr(line, "=")
                if !eq {
                    continue
                }
                k := Trim(SubStr(line, 1, eq - 1))
                v := Trim(SubStr(line, eq + 1))
                if RegExMatch(k, "^Mon(\d+)$", &mm) {
                    p := StrSplit(v, ",")
                    if (p.Length >= 7) {
                        rec.mons[Integer(mm[1])] := { act: UsageStats._I(p[1]), idle: UsageStats._I(p[2]), man: UsageStats._I(p[3])
                            , blk: UsageStats._I(p[4]), trig: UsageStats._I(p[5]), wake: UsageStats._I(p[6]), lng: UsageStats._I(p[7]) }
                    }
                } else if (k = "Refreshes") {
                    rec.ref := UsageStats._I(v)
                } else if (k = "RefreshMs") {
                    rec.refMs := UsageStats._I(v)
                }
            }
            data[name] := rec
        }
        return data
    }

    static _Earliest(data) {
        first := ""
        for day, rec in data {
            if (first = "" || day < first) {
                first := day
            }
        }
        return first
    }

    ; Totals + one row per day between s and e (YYYYMMDD). mon = 0 adds every monitor together.
    static _Agg(data, s, e, mon) {
        agg := { act: 0, idle: 0, man: 0, blk: 0, trig: 0, wake: 0, lng: 0, lngDay: "", ref: 0, refMs: 0, days: 0, rows: []
            , busyDay: "", busyAct: -1, quietDay: "", quietAct: -1 }
        today := SubStr(A_Now, 1, 8)
        d := s
        guard := 0
        while (d <= e && d <= today && guard < 5000) {
            guard += 1
            row := { day: d, hasData: false, act: 0, idle: 0, man: 0, blk: 0, trig: 0, wake: 0, lng: 0 }
            if data.Has(d) {
                rec := data[d]
                for m, b in rec.mons {
                    if (mon != 0 && m != mon) {
                        continue
                    }
                    row.hasData := true
                    row.act += b.act, row.idle += b.idle, row.man += b.man, row.blk += b.blk
                    row.trig += b.trig, row.wake += b.wake
                    row.lng := Max(row.lng, b.lng)
                }
                agg.ref += rec.ref
                agg.refMs += rec.refMs
            }
            if row.hasData {
                agg.days += 1
                agg.act += row.act, agg.idle += row.idle, agg.man += row.man, agg.blk += row.blk
                agg.trig += row.trig, agg.wake += row.wake
                if (row.lng > agg.lng) {
                    agg.lng := row.lng
                    agg.lngDay := d
                }
                if (row.act > agg.busyAct) {
                    agg.busyAct := row.act
                    agg.busyDay := d
                }
                if (agg.quietAct < 0 || row.act < agg.quietAct) {
                    agg.quietAct := row.act
                    agg.quietDay := d
                }
            }
            agg.rows.Push(row)
            d := UsageStats._AddDays(d, 1)
        }
        return agg
    }

    static _Period(n, data) {
        today := SubStr(A_Now, 1, 8)
        mon := UsageStats._AddDays(today, -Mod(A_WDay + 5, 7))    ; Monday of this week (A_WDay: 1 = Sunday)
        if (n = 1) {
            return { s: mon, e: UsageStats._AddDays(mon, 6), ps: UsageStats._AddDays(mon, -7), pe: UsageStats._AddDays(mon, -1) }
        } else if (n = 2) {
            s := UsageStats._AddDays(mon, -7)
            return { s: s, e: UsageStats._AddDays(mon, -1), ps: UsageStats._AddDays(s, -7), pe: UsageStats._AddDays(s, -1) }
        } else if (n = 3) {
            s := UsageStats._AddDays(today, -6)
            return { s: s, e: today, ps: UsageStats._AddDays(s, -7), pe: UsageStats._AddDays(s, -1) }
        } else if (n = 4) {
            s := UsageStats._AddDays(today, -29)
            return { s: s, e: today, ps: UsageStats._AddDays(s, -30), pe: UsageStats._AddDays(s, -1) }
        }
        first := UsageStats._Earliest(data)
        return { s: (first = "" ? today : first), e: today, ps: "", pe: "" }
    }

    ; =========================================================================
    ; 3. Weekly Report window
    ; =========================================================================
    static ShowReport() {
        global UI_Dark_Mode
        if IsObject(UsageStats._Gui) {
            try WinActivate("ahk_id " UsageStats._Gui.Hwnd)
            return
        }
        dark := IsSet(UI_Dark_Mode) ? UI_Dark_Mode : true
        UsageStats._Cache := UsageStats._ReadAll()

        ; monitors that have any history, main monitor first in the list selection
        seen := Map()
        for day, rec in UsageStats._Cache {
            for m, b in rec.mons {
                seen[m] := true
            }
        }
        priIdx := MonitorGetPrimary()
        seen[priIdx] := true
        UsageStats._MonList := [0]
        labels := ["All monitors (combined)"]
        defIdx := 1
        for m, v in seen {
            UsageStats._MonList.Push(m)
            labels.Push("Monitor " m (m = priIdx ? " (main)" : ""))
            if (m = priIdx) {
                defIdx := UsageStats._MonList.Length
            }
        }

        g := Gui("+AlwaysOnTop +ToolWindow -MinimizeBox -DPIScale", "Weekly Report")
        ApplyGuiTheme(g, dark)
        g.MarginX := 16
        g.MarginY := 14
        ctl := Map()
        UsageStats._Ctl := ctl

        tP := g.AddText("x16 y18 w46 +0x100", "Period")
        ddlP := g.AddDropDownList("x64 y14 w176 Choose1", ["This week (Mon-Sun)", "Last week", "Last 7 days", "Last 30 days", "All recorded"])
        tM := g.AddText("x258 y18 w56 +0x100", "Monitor")
        ddlM := g.AddDropDownList("x316 y14 w190 Choose" defIdx, labels)
        btnChart := g.AddButton("x516 y13 w120 h26", "Charts...")

        AddSectionBox(g, 16, 48, 644, 222, "Summary", dark)
        lineCtrls := []
        Loop 10 {
            c := g.AddText("x28 y" (70 + (A_Index - 1) * 19) " w616 +0x100", "")
            StyleControlTheme(c, dark, A_Index >= 7)
            lineCtrls.Push(c)
        }

        AddSectionBox(g, 16, 278, 644, 224, "Daily breakdown", dark)
        lv := g.AddListView("x28 y300 w616 h192 -Multi -HScroll Grid NoSortHdr", ["Date", "Active", "Idle dim", "Manual", "Blackout", "Dim %", "Trig.", "Wakes", "Longest"])
        for i, w in [112, 64, 64, 64, 64, 50, 46, 48, 68] {
            lv.ModifyCol(i, (i = 1) ? w : (w " Right"))    ; numbers right-aligned so columns are easy to compare
        }

        btnCsv   := g.AddButton("x16 y512 w100 h28", "Export CSV")
        ddlExp   := g.AddDropDownList("x+8 yp+2 w210 r10 Choose1", UsageStats.ExportLabels(true))
        btnCopy  := g.AddButton("x+8 yp-2 w120 h28", "Copy summary")
        btnClose := g.AddButton("x+8 yp w84 h28 Default", "Close")

        for c in [tP, tM, ddlP, ddlM, btnChart, lv, ddlExp, btnCsv, btnCopy, btnClose] {
            StyleControlTheme(c, dark)
        }
        ctl["ddlP"] := ddlP
        ctl["ddlM"] := ddlM
        ctl["lines"] := lineCtrls
        ctl["lv"] := lv

        ddlP.OnEvent("Change", (*) => UsageStats._Update())
        ddlM.OnEvent("Change", (*) => UsageStats._Update())
        btnCsv.OnEvent("Click", (*) => UsageStats.ExportByIndex(ddlExp.Value, true))
        ; Charts window opens on the same interval / monitor (report list: week, last week, 7 days, 30 days, all -> chart list)
        btnChart.OnEvent("Click", (*) => UsageStats.ShowCharts([1, 2, 3, 5, 10][ddlP.Value], UsageStats._MonList[ddlM.Value]))
        btnCopy.OnEvent("Click", (*) => UsageStats._CopySummary())
        btnClose.OnEvent("Click", (*) => UsageStats._Close())
        g.OnEvent("Close", (*) => UsageStats._Close())
        g.OnEvent("Escape", (*) => UsageStats._Close())
        UsageStats._Gui := g

        UsageStats._TipCol := 0
        UsageStats._TipFn := ObjBindMethod(UsageStats, "_HeaderTip")
        SetTimer(UsageStats._TipFn, 120)    ; only while this window is open

        UsageStats._Update()
        ShowWithFade(g, "AutoSize Center")
    }

    static _Close() {
        if IsObject(UsageStats._TipFn) {
            SetTimer(UsageStats._TipFn, 0)
            UsageStats._TipFn := ""
            ToolTip(, , , 7)
        }
        g := UsageStats._Gui
        UsageStats._Gui := ""
        UsageStats._Cache := ""
        UsageStats._Ctl := Map()
        if IsObject(g) {
            try g.Destroy()
        }
    }

    ; Shows a short explanation while the mouse rests on a column header of the daily table
    static _HeaderTip() {
        CoordMode("ToolTip", "Screen")    ; AHK v2 default is Client (relative to the active window); the position below is a screen position
        g := UsageStats._Gui
        ctl := UsageStats._Ctl
        if (!IsObject(g) || !ctl.Has("lv")) {
            return
        }
        col := 0
        cx := 0, cy := 0
        try {
            lvHwnd := ctl["lv"].Hwnd
            pt := Buffer(8, 0)
            DllCall("GetCursorPos", "Ptr", pt.Ptr)
            cx := NumGet(pt, 0, "Int")
            cy := NumGet(pt, 4, "Int")
            hdr := DllCall("SendMessageW", "Ptr", lvHwnd, "UInt", 0x101F, "Ptr", 0, "Ptr", 0, "Ptr")    ; LVM_GETHEADER
            hUnder := DllCall("WindowFromPoint", "Int64", (cx & 0xFFFFFFFF) | (cy << 32), "Ptr")
            if (hdr && hUnder = hdr) {
                DllCall("ScreenToClient", "Ptr", hdr, "Ptr", pt.Ptr)
                hit := Buffer(16, 0)    ; HDHITTESTINFO: POINT pt, UINT flags, int iItem
                NumPut("Int", NumGet(pt, 0, "Int"), hit, 0)
                NumPut("Int", NumGet(pt, 4, "Int"), hit, 4)
                DllCall("SendMessageW", "Ptr", hdr, "UInt", 0x1206, "Ptr", 0, "Ptr", hit.Ptr, "Ptr")    ; HDM_HITTEST
                if (NumGet(hit, 8, "UInt") & 0x6) {    ; on a header item (or its divider)
                    col := NumGet(hit, 12, "Int") + 1
                }
            }
        }
        if (col < 1 || col > UsageStats._HeadTips.Length) {
            col := 0
        }
        if (col = UsageStats._TipCol) {
            return
        }
        UsageStats._TipCol := col
        if (col = 0) {
            ToolTip(, , , 7)
        } else {
            ToolTip(UsageStats._HeadTips[col], cx + 14, cy + 24, 7)
        }
    }

    static _CopySummary() {
        txt := ""
        for line in UsageStats._Lines {
            if (line != "") {
                txt .= line "`r`n"
            }
        }
        A_Clipboard := txt
        ToolTip("Summary copied", , , 5)
        SetTimer(() => ToolTip(, , , 5), -1200)
    }

    static _Pct(cur, prev) {
        if (prev <= 0) {
            return ""
        }
        d := (cur - prev) * 100.0 / prev
        return (d >= 0 ? "+" : "") Round(d) "%"
    }

    static _DimPct(a) {
        total := a.act + a.idle + a.man + a.blk
        return (total > 0) ? ((a.idle + a.man + a.blk) * 100.0 / total) : 0.0
    }

    ; dd/MM/yyyy
    static _D(ymd) {
        return FormatTime(ymd "000000", "dd/MM/yyyy")
    }

    ; "Mon 24/11/2026"
    static _DayLabel(ymd) {
        return FormatTime(ymd "000000", "ddd dd/MM/yyyy")
    }

    ; "01-11-2026" (slashes are not allowed in file names)
    static _DFile(ymd) {
        return FormatTime(ymd "000000", "dd-MM-yyyy")
    }

    ; Recomputes everything from the cached history (cheap: no disk access)
    static _Update() {
        ctl := UsageStats._Ctl
        if (!IsObject(UsageStats._Gui) || !ctl.Has("ddlP")) {
            return
        }
        data := UsageStats._Cache
        pIdx := ctl["ddlP"].Value
        mIdx := ctl["ddlM"].Value
        mon := UsageStats._MonList[mIdx]
        per := UsageStats._Period(pIdx, data)
        UsageStats._CurS := per.s
        UsageStats._CurE := per.e
        agg := UsageStats._Agg(data, per.s, per.e, mon)
        prev := (per.ps != "") ? UsageStats._Agg(data, per.ps, per.pe, mon) : ""
        pri := UsageStats._Agg(data, per.s, per.e, MonitorGetPrimary())

        L := []
        L.Push("Period:  " UsageStats._D(per.s) "  to  " UsageStats._D(per.e) "     |     " agg.days " day" (agg.days = 1 ? "" : "s") " with data")
        if (agg.days = 0) {
            L.Push("No usage recorded for this period yet. History is collected while OLED Engine runs.")
            while (L.Length < 10) {
                L.Push("")
            }
        } else {
            dimMs := agg.idle + agg.man + agg.blk
            pct := UsageStats._DimPct(agg)
            avgAct := agg.act // agg.days
            actDelta := (prev != "") ? UsageStats._Pct(agg.act, prev.act) : ""
            dimDelta := (prev != "") ? UsageStats._Pct(dimMs, prev.idle + prev.man + prev.blk) : ""
            L.Push("Active (screen on):  " FormatDuration(agg.act, false) "     |     avg " FormatDuration(avgAct, false) " / day" (actDelta != "" ? "     |     " actDelta " vs previous period" : ""))
            L.Push("Dimmed / blackout:  " FormatDuration(dimMs, false) "     |     dim ratio " Round(pct, 1) "%" (dimDelta != "" ? "     |     " dimDelta " vs previous period" : ""))
            L.Push("        Idle dim " FormatDuration(agg.idle, false) "     |     Manual dim " FormatDuration(agg.man, false) "     |     Manual blackout " FormatDuration(agg.blk, false))
            L.Push("Dim / blackout triggers:  " agg.trig "     |     Wakes:  " agg.wake "     |     avg " Round(agg.trig / agg.days, 1) " triggers / day")
            L.Push("Longest active stretch:  " FormatDuration(agg.lng, false) (agg.lngDay != "" ? "   (" UsageStats._DayLabel(agg.lngDay) ")" : ""))
            busy := (agg.busyDay != "") ? ("Busiest:  " UsageStats._DayLabel(agg.busyDay) "  (" FormatDuration(agg.busyAct, false) ")") : ""
            quiet := (agg.days > 1 && agg.quietDay != "") ? ("     |     Quietest:  " UsageStats._DayLabel(agg.quietDay) "  (" FormatDuration(agg.quietAct, false) ")") : ""
            L.Push(busy quiet)

            ; pixel refresh (counted for Monitor 1, like the reminder itself)
            lastTxt := "none recorded yet"
            stamp := ""
            try stamp := IniRead(UsageStats._Ini(), "Meta", "LastRefresh", "")
            if RegExMatch(stamp, "^\d{14}$") {
                ago := DateDiff(A_Now, stamp, "Days")
                lastTxt := FormatTime(stamp, "dd/MM/yyyy") " (" (ago <= 0 ? "today" : ago " day" (ago = 1 ? "" : "s") " ago") ")"
            }
            avgAtRef := (agg.ref > 0) ? ("     |     avg active time at refresh " FormatDuration(agg.refMs // agg.ref, false)) : ""
            L.Push("Pixel refreshes this period:  " agg.ref "     |     last:  " lastTxt avgAtRef)
            L.Push(UsageStats._RefreshLine(pri))
            L.Push("Compared with:  " (per.ps != "" ? (UsageStats._D(per.ps) "  to  " UsageStats._D(per.pe) "  (previous period)") : "nothing (all-time view)"))
        }
        UsageStats._Lines := L
        for i, c in ctl["lines"] {
            StatsSetText(c, (i <= L.Length) ? L[i] : "")
        }

        lv := ctl["lv"]
        lv.Opt("-Redraw")
        lv.Delete()
        for row in agg.rows {
            if row.hasData {
                lv.Add("", UsageStats._DayLabel(row.day), FormatDuration(row.act, false), FormatDuration(row.idle, false)
                    , FormatDuration(row.man, false), FormatDuration(row.blk, false)
                    , Round(UsageStats._DimPct(row), 1) "%", row.trig, row.wake, FormatDuration(row.lng, false))
            } else {
                lv.Add("", UsageStats._DayLabel(row.day), "-", "-", "-", "-", "-", "-", "-", "-")
            }
        }
        if (agg.days > 0) {
            if (agg.days > 1) {
                n := agg.days
                lv.Add("", "Average / day", FormatDuration(agg.act // n, false), FormatDuration(agg.idle // n, false)
                    , FormatDuration(agg.man // n, false), FormatDuration(agg.blk // n, false)
                    , Round(UsageStats._DimPct(agg), 1) "%", Round(agg.trig / n, 1), Round(agg.wake / n, 1), FormatDuration(agg.lng, false))
            }
            lv.Add("", "TOTAL", FormatDuration(agg.act, false), FormatDuration(agg.idle, false)
                , FormatDuration(agg.man, false), FormatDuration(agg.blk, false)
                , Round(UsageStats._DimPct(agg), 1) "%", agg.trig, agg.wake, FormatDuration(agg.lng, false))
        }
        lv.Opt("+Redraw")
    }

    ; Status of the pixel-refresh counter + a simple estimate of when it will be due at the pace of this period
    static _RefreshLine(pri) {
        global oledActiveMsSinceRefresh
        st := GetOledRefreshStatus()
        if (st.thresholdMs <= 0) {
            return "Since last refresh: " FormatDuration(oledActiveMsSinceRefresh, false) " active (reminder is off)"
        }
        txt := "Since last refresh: " FormatDuration(oledActiveMsSinceRefresh, false) " of " FormatDuration(st.thresholdMs, false) " target (" Round(st.pct) "%)"
        if (st.remainingMs <= 0) {
            return txt "   |   refresh is overdue"
        }
        if (pri.days > 0 && pri.act > 0) {
            perDay := pri.act / pri.days
            txt .= "   |   due in about " Round(st.remainingMs / perDay, 1) " days at this pace"
        }
        return txt
    }

    ; =========================================================================
    ; 3b. Charts window: bars for every interval, stacked time breakdown, hover details, live view
    ; =========================================================================
    static _SegCols    := ["2ECC71", "F5B041", "5DADE2", "AF7AC5"]    ; active / idle dim / manual dim / blackout
    static _SegNames   := ["Active", "Idle dim", "Manual dim", "Blackout"]
    static _KindNames  := ["Time breakdown (stacked)", "Active time", "Dim ratio (%)", "Dim / blackout triggers", "Longest active stretch"]
    static _KindCols   := ["2ECC71", "2ECC71", "F5B041", "5DADE2", "48C9B0"]
    static _ChartPeriods := ["This week (Mon-Sun)", "Last week", "Last 7 days", "Last 14 days", "Last 30 days", "This month", "Last month", "Last 90 days", "This year", "All recorded"]
    static _MaxSlots   := 42
    static _PX := 84
    static _PY := 122
    static _PW := 680
    static _PH := 230
    static _CGui := ""
    static _CCtl := Map()
    static _CData := ""
    static _CDay := ""
    static _CMonList := []
    static _CSegs := []
    static _CLbls := []
    static _CTips := []
    static _CTipMap := Map()
    static _CGeo := Map()
    static _CCol := ""
    static _CTipShown := ""
    static _CLiveFn := ""
    static _CHoverFn := ""

    ; pIdx: 1-10 as in the Charts period list (the Weekly Report passes its own selection), mon: 0 = all monitors
    static ShowCharts(pIdx := 1, mon := 0) {
        global UI_Dark_Mode
        if IsObject(UsageStats._CGui) {
            try WinActivate("ahk_id " UsageStats._CGui.Hwnd)
            return
        }
        dark := IsSet(UI_Dark_Mode) ? UI_Dark_Mode : true
        UsageStats._CData := UsageStats._ReadAll()
        UsageStats._CDay := SubStr(A_Now, 1, 8)

        seen := Map()
        for day, rec in UsageStats._CData {
            for m, b in rec.mons {
                seen[m] := true
            }
        }
        priIdx := MonitorGetPrimary()
        seen[priIdx] := true
        UsageStats._CMonList := [0]
        labels := ["All monitors (combined)"]
        mIdx := 1
        for m, v in seen {
            UsageStats._CMonList.Push(m)
            labels.Push("Monitor " m (m = priIdx ? " (main)" : ""))
            if (m = mon) {
                mIdx := UsageStats._CMonList.Length
            }
        }

        PX := UsageStats._PX, PY := UsageStats._PY, PW := UsageStats._PW, PH := UsageStats._PH
        gridCol := dark ? "3A3D45" : "CDD1D9"
        g := Gui("+AlwaysOnTop +ToolWindow -MinimizeBox -DPIScale", "Usage Charts")
        ApplyGuiTheme(g, dark)
        g.MarginX := 16
        g.MarginY := 14
        ctl := Map()
        UsageStats._CCtl := ctl

        ddlP := g.AddDropDownList("x16 y14 w160 Choose" Min(Max(pIdx, 1), UsageStats._ChartPeriods.Length), UsageStats._ChartPeriods)
        ddlM := g.AddDropDownList("x184 y14 w190 Choose" mIdx, labels)
        ddlK := g.AddDropDownList("x382 y14 w240 Choose1", UsageStats._KindNames)
        chk := g.AddCheckbox("x634 y17 w140 Checked", "Live (every 2 s)")
        txtSum := g.AddText("x16 y54 w764 +0x100", "")
        txtSub := g.AddText("x16 y78 w764 +0x100", "")
        StyleControlTheme(txtSub, dark, true)

        ; grid lines + axis labels (5 steps)
        axis := []
        Loop 5 {
            i := A_Index - 1
            y := PY + PH - Round(i * PH / 4)
            g.AddProgress("x" PX " y" y " w" PW " h1 -Theme -E0x20000 Background" gridCol)
            a := g.AddText("x16 y" (y - 9) " w" (PX - 24) " h18 Right +0x100", "")
            StyleControlTheme(a, dark, true)
            axis.Push(a)
        }

        ; bar slots: 4 stacked segments + a label each
        UsageStats._CSegs := []
        UsageStats._CLbls := []
        UsageStats._CTips := []
        UsageStats._CTipMap := Map()
        UsageStats._CGeo := Map()
        UsageStats._CCol := UsageStats._SegCols[1]
        Loop UsageStats._MaxSlots {
            slot := A_Index
            arr := []
            for col in UsageStats._SegCols {
                p := g.AddProgress("x0 y0 w1 h1 Hidden -Theme -E0x20000 Background" col)
                arr.Push(p)
                UsageStats._CTipMap[p.Hwnd] := slot
            }
            l := g.AddText("x0 y0 w40 h34 Center Hidden +0x100", "")
            StyleControlTheme(l, dark, true)
            UsageStats._CTipMap[l.Hwnd] := slot
            UsageStats._CSegs.Push(arr)
            UsageStats._CLbls.Push(l)
            UsageStats._CTips.Push("")
        }

        ; legend
        legSw := []
        legTx := []
        legY := PY + PH + 50
        Loop 4 {
            k := A_Index
            sw := g.AddProgress("x" (PX + (k - 1) * 140) " y" (legY + 4) " w12 h12 -Theme -E0x20000 Background" UsageStats._SegCols[k])
            tx := g.AddText("x" (PX + (k - 1) * 140 + 18) " y" legY " w118 h20 +0x100", UsageStats._SegNames[k])
            StyleControlTheme(tx, dark)
            legSw.Push(sw)
            legTx.Push(tx)
        }

        for c in [ddlP, ddlM, ddlK, chk] {
            StyleControlTheme(c, dark)
        }
        StyleControlTheme(txtSum, dark)
        ctl["ddlP"] := ddlP
        ctl["ddlM"] := ddlM
        ctl["ddlK"] := ddlK
        ctl["chk"] := chk
        ctl["sum"] := txtSum
        ctl["sub"] := txtSub
        ctl["axis"] := axis
        ctl["legSw"] := legSw
        ctl["legTx"] := legTx

        ddlP.OnEvent("Change", (*) => UsageStats._ChartUpdate())
        ddlM.OnEvent("Change", (*) => UsageStats._ChartUpdate())
        ddlK.OnEvent("Change", (*) => UsageStats._ChartUpdate())
        chk.OnEvent("Click", (*) => UsageStats._ChartUpdate())
        g.OnEvent("Close", (*) => UsageStats._ChartClose())
        g.OnEvent("Escape", (*) => UsageStats._ChartClose())
        UsageStats._CGui := g

        UsageStats._ChartUpdate()
        UsageStats._CTipShown := ""
        UsageStats._CLiveFn := ObjBindMethod(UsageStats, "_ChartLiveTick")
        UsageStats._CHoverFn := ObjBindMethod(UsageStats, "_ChartHover")
        SetTimer(UsageStats._CLiveFn, 2000)    ; only while this window is open
        SetTimer(UsageStats._CHoverFn, 120)
        ShowWithFade(g, "AutoSize Center")
    }

    static _ChartClose() {
        if IsObject(UsageStats._CLiveFn) {
            SetTimer(UsageStats._CLiveFn, 0)
            UsageStats._CLiveFn := ""
        }
        if IsObject(UsageStats._CHoverFn) {
            SetTimer(UsageStats._CHoverFn, 0)
            UsageStats._CHoverFn := ""
        }
        ToolTip(, , , 8)
        g := UsageStats._CGui
        UsageStats._CGui := ""
        UsageStats._CData := ""
        UsageStats._CCtl := Map()
        UsageStats._CSegs := []
        UsageStats._CLbls := []
        UsageStats._CTipMap := Map()
        UsageStats._CGeo := Map()
        if IsObject(g) {
            try g.Destroy()
        }
    }

    ; Live view: today's bar follows the numbers in memory (history is read from disk only once, when the window opens)
    static _ChartLiveTick() {
        if !IsObject(UsageStats._CGui) {
            return
        }
        if !UsageStats._CCtl["chk"].Value {
            return
        }
        today := SubStr(A_Now, 1, 8)
        if (today != UsageStats._CDay) {    ; midnight passed: reload the history once
            UsageStats._CData := UsageStats._ReadAll()
            UsageStats._CDay := today
        }
        UsageStats._ChartUpdate()
    }

    ; today's record rebuilt from the in-memory counters (no disk access)
    static _LiveToday(data) {
        UsageStats._Ensure()
        rec := { mons: Map(), ref: UsageStats._Ref, refMs: UsageStats._RefMs }
        for mon, b in UsageStats._Mons {
            rec.mons[mon] := { act: b.act, idle: b.idle, man: b.man, blk: b.blk, trig: b.trig, wake: b.wake, lng: b.lng }
        }
        data[UsageStats._Day] := rec
    }

    static _ChartRange(idx, data) {
        today := SubStr(A_Now, 1, 8)
        mon := UsageStats._AddDays(today, -Mod(A_WDay + 5, 7))
        if (idx = 1) {
            return { s: mon, e: UsageStats._AddDays(mon, 6) }
        } else if (idx = 2) {
            return { s: UsageStats._AddDays(mon, -7), e: UsageStats._AddDays(mon, -1) }
        } else if (idx = 3) {
            return { s: UsageStats._AddDays(today, -6), e: today }
        } else if (idx = 4) {
            return { s: UsageStats._AddDays(today, -13), e: today }
        } else if (idx = 5) {
            return { s: UsageStats._AddDays(today, -29), e: today }
        } else if (idx = 6) {
            s := SubStr(today, 1, 6) "01"
            nextFirst := FormatTime(DateAdd(s "000000", 32, "Days"), "yyyyMM") "01"
            return { s: s, e: UsageStats._AddDays(nextFirst, -1) }
        } else if (idx = 7) {
            e := UsageStats._AddDays(SubStr(today, 1, 6) "01", -1)
            return { s: SubStr(e, 1, 6) "01", e: e }
        } else if (idx = 8) {
            return { s: UsageStats._AddDays(today, -89), e: today }
        } else if (idx = 9) {
            return { s: SubStr(today, 1, 4) "0101", e: SubStr(today, 1, 4) "1231" }
        }
        first := UsageStats._Earliest(data)
        return { s: (first = "" ? today : first), e: today }
    }

    ; days -> bars: one per day (up to 40 days), per week (Mon-Sun, up to 280 days), otherwise per month
    static _Buckets(rows, mode) {
        out := []
        cur := ""
        for row in rows {
            key := row.day
            if (mode = "week") {
                wd := Integer(FormatTime(row.day "000000", "WDay"))
                key := UsageStats._AddDays(row.day, -Mod(wd + 5, 7))
            } else if (mode = "month") {
                key := SubStr(row.day, 1, 6)
            }
            if (!IsObject(cur) || cur.key != key) {
                cur := UsageStats._NewChartBucket(key, row.day)
                out.Push(cur)
            }
            cur.to := row.day
            if row.hasData {
                cur.has := true
                cur.days += 1
                cur.act += row.act
                cur.idle += row.idle
                cur.man += row.man
                cur.blk += row.blk
                cur.trig += row.trig
                cur.wake += row.wake
                cur.lng := Max(cur.lng, row.lng)
            }
        }
        return out
    }

    static _NewChartBucket(key, day) {
        return { key: key, from: day, to: day, has: false, days: 0, act: 0, idle: 0, man: 0, blk: 0, trig: 0, wake: 0, lng: 0, v: 0 }
    }

    static _NiceMax(v) {
        if (v <= 0) {
            return 1
        }
        e10 := 10 ** Floor(Log(v))
        f := v / e10
        nf := (f <= 1) ? 1 : ((f <= 2) ? 2 : ((f <= 5) ? 5 : 10))
        return nf * e10
    }

    static _NumTxt(v) {
        r := Round(v, 1)
        return (r = Floor(r)) ? Floor(r) : r
    }

    static _BucketLabel(b, mode, n) {
        if (mode = "day") {
            return (n <= 16) ? FormatTime(b.from "000000", "ddd`ndd/MM") : FormatTime(b.from "000000", "dd")
        } else if (mode = "week") {
            return FormatTime(b.from "000000", "dd/MM")
        }
        return FormatTime(b.from "000000", "MMM`nyyyy")
    }

    static _BucketTip(b, mode) {
        if (mode = "day") {
            t := UsageStats._DayLabel(b.from)
        } else if (mode = "week") {
            t := "Week  " UsageStats._D(b.from) " - " UsageStats._D(b.to)
        } else {
            t := FormatTime(b.from "000000", "MMMM yyyy")
        }
        if !b.has {
            return t "`nNo usage recorded"
        }
        t .= "`nActive  " FormatDuration(b.act, false)
        t .= "`nIdle dim  " FormatDuration(b.idle, false)
        t .= "`nManual dim  " FormatDuration(b.man, false)
        t .= "`nBlackout  " FormatDuration(b.blk, false)
        t .= "`nDim ratio  " Round(UsageStats._DimPct(b), 1) "%"
        t .= "`nTriggers  " b.trig "   |   Wakes  " b.wake
        t .= "`nLongest active stretch  " FormatDuration(b.lng, false)
        if (b.days > 1) {
            t .= "`n" b.days " days with data   |   avg active " FormatDuration(b.act // b.days, false) " / day"
        }
        return t
    }

    ; moves / shows / hides a bar piece, only touching the control when something changed (keeps the live view smooth)
    static _Place(ctl, x, y, w, h) {
        geo := UsageStats._CGeo
        key := ctl.Hwnd
        if (w <= 0 || h <= 0) {
            if (geo.Has(key) && geo[key] != "") {
                ctl.Visible := false
                geo[key] := ""
            }
            return
        }
        sig := x "," y "," w "," h
        if (!geo.Has(key) || geo[key] != sig) {
            wasHidden := !geo.Has(key) || geo[key] = ""
            ctl.Move(x, y, w, h)
            if wasHidden {
                ctl.Visible := true
            }
            geo[key] := sig
        }
    }

    static _SetText(ctl, txt) {
        if (ctl.Text != txt) {
            ctl.Text := txt
        }
    }

    static _ChartUpdate() {
        g := UsageStats._CGui
        if !IsObject(g) {
            return
        }
        c := UsageStats._CCtl
        data := UsageStats._CData
        today := SubStr(A_Now, 1, 8)
        UsageStats._LiveToday(data)
        mon := UsageStats._CMonList[c["ddlM"].Value]
        kind := c["ddlK"].Value
        rg := UsageStats._ChartRange(c["ddlP"].Value, data)
        agg := UsageStats._Agg(data, rg.s, rg.e, mon)
        rows := agg.rows
        mode := "day"
        if (rows.Length > 280) {
            mode := "month"
        } else if (rows.Length > 40) {
            mode := "week"
        }
        bk := UsageStats._Buckets(rows, mode)
        if (mode = "day" && c["ddlP"].Value != 9) {    ; days still to come in a running week / month show as empty slots
            d := UsageStats._AddDays(rows.Length ? rows[rows.Length].day : today, 1)
            while (d <= rg.e && bk.Length < 40) {
                bk.Push(UsageStats._NewChartBucket(d, d))
                d := UsageStats._AddDays(d, 1)
            }
        }
        n := Min(bk.Length, UsageStats._MaxSlots)

        ; value per bar + scale
        maxV := 0
        for b in bk {
            if (kind = 1) {
                v := b.act + b.idle + b.man + b.blk
            } else if (kind = 2) {
                v := b.act
            } else if (kind = 3) {
                v := b.has ? UsageStats._DimPct(b) : 0
            } else if (kind = 4) {
                v := b.trig
            } else {
                v := b.lng
            }
            b.v := v
            maxV := Max(maxV, v)
        }
        unit := "", unitDiv := 1
        if (kind = 3) {
            scaleTop := 100
            unit := "%"
        } else if (kind = 1 || kind = 2 || kind = 5) {
            vMin := maxV / 60000
            if (vMin > 150) {
                unit := "h", unitDiv := 3600000
                scaleTop := UsageStats._NiceMax(vMin / 60) * 3600000
            } else {
                unit := "m", unitDiv := 60000
                scaleTop := UsageStats._NiceMax(Max(vMin, 1)) * 60000
            }
        } else {
            scaleTop := UsageStats._NiceMax(Max(maxV, 4))
        }
        axis := c["axis"]
        Loop 5 {
            i := A_Index - 1
            UsageStats._SetText(axis[i + 1], UsageStats._NumTxt(scaleTop * i / 4 / unitDiv) unit)
        }

        ; colours: the single-bar views use one colour on the first segment
        wantCol := (kind = 1) ? UsageStats._SegCols[1] : UsageStats._KindCols[kind]
        if (wantCol != UsageStats._CCol) {
            for segs in UsageStats._CSegs {
                segs[1].Opt("Background" wantCol)
            }
            UsageStats._CCol := wantCol
        }

        PX := UsageStats._PX, PY := UsageStats._PY, PW := UsageStats._PW, PH := UsageStats._PH
        base := PY + PH
        slotW := PW / n
        barW := Min(72, Max(3, Floor(slotW * 0.7)))
        labelPx := (mode = "day") ? ((n <= 16) ? 46 : 18) : ((mode = "week") ? 40 : 52)
        step := Max(1, Ceil(labelPx / slotW))
        Loop UsageStats._MaxSlots {
            i := A_Index
            segs := UsageStats._CSegs[i]
            lbl := UsageStats._CLbls[i]
            if (i > n) {
                for seg in segs {
                    UsageStats._Place(seg, 0, 0, 0, 0)
                }
                UsageStats._Place(lbl, 0, 0, 0, 0)
                UsageStats._CTips[i] := ""
                continue
            }
            b := bk[i]
            bx := Round(PX + (i - 1) * slotW + (slotW - barW) / 2)
            if (kind = 1) {
                vs := [b.act, b.idle, b.man, b.blk]
                cum := 0
                for k, seg in segs {
                    lo := Round(cum / scaleTop * PH)
                    cum += vs[k]
                    h := Round(cum / scaleTop * PH) - lo
                    if (vs[k] > 0 && h < 1) {
                        h := 1
                    }
                    UsageStats._Place(seg, bx, base - lo - h, barW, h)
                }
            } else {
                h := Round(b.v / scaleTop * PH)
                if (b.v > 0 && h < 1) {
                    h := 1
                }
                UsageStats._Place(segs[1], bx, base - h, barW, h)
                Loop 3 {
                    UsageStats._Place(segs[A_Index + 1], 0, 0, 0, 0)
                }
            }
            boxW := Max(Round(slotW), labelPx)
            lx := Max(4, Round(PX + (i - 1) * slotW + slotW / 2 - boxW / 2))
            UsageStats._SetText(lbl, (Mod(i - 1, step) = 0) ? UsageStats._BucketLabel(b, mode, n) : "")
            UsageStats._Place(lbl, lx, base + 6, boxW, 34)
            UsageStats._CTips[i] := UsageStats._BucketTip(b, mode)
        }

        ; legend
        legSw := c["legSw"]
        legTx := c["legTx"]
        if (kind = 1) {
            Loop 4 {
                legSw[A_Index].Visible := true
                legTx[A_Index].Visible := true
                UsageStats._SetText(legTx[A_Index], UsageStats._SegNames[A_Index])
            }
            legSw[1].Opt("Background" UsageStats._SegCols[1])
        } else {
            legSw[1].Opt("Background" wantCol)
            legSw[1].Visible := true
            legTx[1].Visible := true
            UsageStats._SetText(legTx[1], UsageStats._KindNames[kind])
            Loop 3 {
                legSw[A_Index + 1].Visible := false
                legTx[A_Index + 1].Visible := false
            }
        }

        ; summary lines
        dimMs := agg.idle + agg.man + agg.blk
        if (agg.days = 0) {
            UsageStats._SetText(c["sum"], "No usage recorded for this period yet. History is collected while OLED Engine runs.")
        } else {
            UsageStats._SetText(c["sum"], "Active " FormatDuration(agg.act, false) "     |     Dimmed / blackout " FormatDuration(dimMs, false) " (" Round(UsageStats._DimPct(agg), 1) "%)     |     Triggers " agg.trig "     |     Wakes " agg.wake "     |     " agg.days " day" (agg.days = 1 ? "" : "s") " with data")
        }
        per := (mode = "day") ? "one bar per day" : ((mode = "week") ? "one bar per week (Mon-Sun)" : "one bar per month")
        live := (c["chk"].Value && rg.e >= today) ? "     |     live" : ""
        UsageStats._SetText(c["sub"], UsageStats._D(rg.s) " - " UsageStats._D(rg.e) "     |     " per "     |     hover a bar for details" live)
    }

    ; tooltip with the numbers of the bar under the mouse
    static _ChartHover() {
        if !IsObject(UsageStats._CGui) {
            return
        }
        CoordMode("ToolTip", "Screen")
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt.Ptr)
        cx := NumGet(pt, 0, "Int")
        cy := NumGet(pt, 4, "Int")
        h := DllCall("WindowFromPoint", "Int64", (cx & 0xFFFFFFFF) | (cy << 32), "Ptr")
        tip := ""
        if (h && UsageStats._CTipMap.Has(h)) {
            slot := UsageStats._CTipMap[h]
            if (slot <= UsageStats._CTips.Length) {
                tip := UsageStats._CTips[slot]
            }
        }
        if (tip = UsageStats._CTipShown) {
            return
        }
        UsageStats._CTipShown := tip
        if (tip = "") {
            ToolTip(, , , 8)
        } else {
            ToolTip(tip, cx + 14, cy + 24, 8)
        }
    }

    ; =========================================================================
    ; 4. CSV export
    ; =========================================================================
    static _ExportPeriod() {
        data := UsageStats._ReadAll()    ; fresh read, includes the numbers up to this second
        UsageStats._ExportRange(data, UsageStats._CurS, UsageStats._CurE)
    }

    ; Labels for an export drop-down. withCurrent = first entry is "what the report window is showing".
    static ExportLabels(withCurrent := false) {
        out := []
        if withCurrent {
            out.Push("Current report view")
        }
        for label in UsageStats._ExpLabels {
            out.Push(label)
        }
        return out
    }

    ; Exports the range picked at position idx of ExportLabels(withCurrent)
    static ExportByIndex(idx, withCurrent := false) {
        if (withCurrent) {
            if (idx = 1) {
                UsageStats._ExportPreset("view")
                return
            }
            idx -= 1
        }
        if (idx >= 1 && idx <= UsageStats._ExpKeys.Length) {
            UsageStats._ExportPreset(UsageStats._ExpKeys[idx])
        }
    }

    static _ExportPreset(key, *) {
        data := UsageStats._ReadAll()
        today := SubStr(A_Now, 1, 8)
        s := "", e := today
        if (key = "view") {
            s := UsageStats._CurS
            e := UsageStats._CurE
        } else if (key = "today") {
            s := today
        } else if (key = "thismonth") {
            s := SubStr(today, 1, 6) "01"
        } else if (key = "lastmonth") {
            e := UsageStats._AddDays(SubStr(today, 1, 6) "01", -1)
            s := SubStr(e, 1, 6) "01"
        } else if (key = "thisyear") {
            s := SubStr(today, 1, 4) "0101"
        } else if (key = "all") {
            s := UsageStats._Earliest(data)
        } else if IsInteger(key) {
            s := UsageStats._AddDays(today, -(Integer(key) - 1))
        }
        if (s = "") {
            MsgBox("No usage history has been recorded yet.", "Weekly Report", 0x40)
            return
        }
        UsageStats._ExportRange(data, s, e)
    }

    ; Stats tab button: everything that has been recorded
    static ExportAllDialog() {
        data := UsageStats._ReadAll()
        first := UsageStats._Earliest(data)
        if (first = "") {
            MsgBox("No usage history has been recorded yet.", "Weekly Report", 0x40)
            return
        }
        UsageStats._ExportRange(data, first, SubStr(A_Now, 1, 8))
    }

    static _ExportRange(data, s, e) {
        if (s = "" || e = "") {
            return
        }
        hasAny := false
        for day in data {
            if (day >= s && day <= e) {
                hasAny := true
                break
            }
        }
        if !hasAny {
            MsgBox("No usage was recorded between " UsageStats._D(s) " and " UsageStats._D(e) ".", "Weekly Report", 0x40)
            return
        }
        def := A_Desktop "\OLED_Engine_usage_" UsageStats._DFile(s) "_to_" UsageStats._DFile(e) ".csv"
        path := FileSelect("S16", def, "Export usage history to CSV", "CSV files (*.csv)")
        if (path = "") {
            return
        }
        if !RegExMatch(path, "i)\.csv$") {
            path .= ".csv"
        }
        try {
            n := UsageStats._WriteCsv(data, s, e, path)
        } catch as err {
            MsgBox("The file could not be written:`n" err.Message, "Weekly Report", 0x10)
            return
        }
        MsgBox("Exported " n " rows to:`n" path, "Weekly Report", 0x40)
    }

    static _Join(arr, sep) {
        out := ""
        for i, v in arr {
            out .= (i = 1 ? "" : sep) v
        }
        return out
    }

    ; One row per day per monitor. Separator and decimal mark follow the Windows regional settings,
    ; so the file opens correctly in Excel (e.g. ";" and "," in France). UTF-8 with BOM.
    static _WriteCsv(data, s, e, path) {
        sep := ",", dec := "."
        try sep := RegRead("HKEY_CURRENT_USER\Control Panel\International", "sList")
        try dec := RegRead("HKEY_CURRENT_USER\Control Panel\International", "sDecimal")
        if (sep = "") {
            sep := ","
        }
        if (dec = "" || dec = sep) {
            dec := "."
        }
        f := FileOpen(path, "w", "UTF-8")
        if !IsObject(f) {
            throw Error("Cannot open the file for writing.")
        }
        ; Monitor first and spelled out ("Monitor 1"), rows grouped by monitor then date, short headers that fit Excel's default column width
        f.Write(StrReplace("Monitor;Date;Day;Active min;Idle min;Manual min;Black min;Dim %;Trig;Wakes;Long min;Refresh", ";", sep) "`r`n")
        byMon := Map()
        n := 0
        d := s
        guard := 0
        while (d <= e && d <= SubStr(A_Now, 1, 8) && guard < 5000) {
            guard += 1
            if data.Has(d) {
                rec := data[d]
                firstRow := true
                for m, b in rec.mons {
                    total := b.act + b.idle + b.man + b.blk
                    pct := (total > 0) ? Round((b.idle + b.man + b.blk) * 100.0 / total, 1) : 0
                    pctTxt := StrReplace(pct "", ".", dec)
                    ; pixel refreshes belong to Monitor 1's counter: written once per day, on the first row of that day
                    cols := ["Monitor " m, FormatTime(d "000000", "dd/MM/yyyy"), FormatTime(d "000000", "ddd"), Round(b.act / 60000), Round(b.idle / 60000), Round(b.man / 60000)
                        , Round(b.blk / 60000), pctTxt, b.trig, b.wake, Round(b.lng / 60000), (firstRow ? rec.ref : 0)]
                    if !byMon.Has(m) {
                        byMon[m] := []
                    }
                    byMon[m].Push(UsageStats._Join(cols, sep))
                    firstRow := false
                    n += 1
                }
            }
            d := UsageStats._AddDays(d, 1)
        }
        for m, rows in byMon {    ; Map enumerates in key order: Monitor 1 block, then Monitor 2, ...
            for line in rows {
                f.Write(line "`r`n")
            }
        }
        f.Close()
        return n
    }
}