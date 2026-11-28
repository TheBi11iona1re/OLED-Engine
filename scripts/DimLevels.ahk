; ==============================================================================
; DimLevels.ahk  -  Which dim level, overlay alpha and idle timeout applies to each monitor right now
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (9):
;   ClearPrimaryPreDim, ExtraMonOverlayAlpha, GetEffectiveExtraMonDimPercent, GetEffectiveExtraMonAlpha,
;   GetEffectiveExtraMonTimeoutSec, GetActivePrimaryDimAlpha, GetActiveExtraDimAlpha,
;   GetPrimaryTimeoutSeconds, GetExtraTimeoutSeconds
; ==============================================================================

; [gentle] Takes Monitor 1's pre-dim back out (only if the overlay is still the pre-dim itself)
ClearPrimaryPreDim() {
    global primaryPreDimAlpha, targetPrimaryAlpha
    if (primaryPreDimAlpha = 0) {
        return
    }
    if (targetPrimaryAlpha = primaryPreDimAlpha) {
        StartPrimaryOverlayFade(0)
    }
    primaryPreDimAlpha := 0
}

; [gentle] The alpha an overlay on Monitors 2+ fades to: the monitor's full dim level, or the pre-dim share of it while only the heads-up is showing
ExtraMonOverlayAlpha(monIdx) {
    global extraMonPreDimSet, extraMonDimmedSet, isManualExtraDimOn, manualExtraMonSet
    a := GetEffectiveExtraMonAlpha(monIdx)
    if (extraMonPreDimSet.Has(monIdx) && !extraMonDimmedSet.Has(monIdx) && !isManualExtraDimOn && !manualExtraMonSet.Has(monIdx)) {
        return Max(1, Round(a * GENTLE_LEVEL))
    }
    return a
}

GetEffectiveExtraMonDimPercent(monIdx) {
    presetDim := GetPresetValue("m2Dim")
    if (presetDim > 0) {
        return Min(100, presetDim)
    }
    useHdr := GetExtraMonSetting(monIdx, "HdrSdrMode") && GetMonitorHdrInfo(monIdx).enabled
    return useHdr ? GetExtraMonSetting(monIdx, "HdrDimPercent") : GetExtraMonSetting(monIdx, "DimPercent")
}

GetEffectiveExtraMonAlpha(monIdx) {
    return Round(Max(0, Min(100, GetEffectiveExtraMonDimPercent(monIdx))) * 2.55)
}

GetEffectiveExtraMonTimeoutSec(monIdx, ctx := "") {
    if (ctx = "") {
        ctx := GetMonitorContext(monIdx)
    }
    presetSec := GetPresetValue("m2Sec")
    if (presetSec > 0) {
        return presetSec
    }
    useHdr := GetExtraMonSetting(monIdx, "HdrSdrMode") && GetMonitorHdrInfo(monIdx).enabled
    switch ctx {
        case "comp_game":
            return GetExtraMonSetting(monIdx, useHdr ? "HdrComp" : "SdrComp")
        case "normal_game":
            return GetExtraMonSetting(monIdx, useHdr ? "HdrNorm" : "SdrNorm")
        case "movie_paused":
            return GetExtraMonSetting(monIdx, useHdr ? "HdrPause" : "SdrPause")
        default:
            return GetExtraMonSetting(monIdx, useHdr ? "HdrDesk" : "SdrDesk")
    }
}

GetActivePrimaryDimAlpha() {
    global Primary_Dim_Alpha, Primary_HDR_Dim_Alpha, OLED_HDR_SDR_Mode_Enabled
    presetDim := GetPresetValue("m1Dim")
    if (presetDim > 0) {
        return Round(Min(100, presetDim) * 2.55)
    }
    return (!OLED_HDR_SDR_Mode_Enabled || !IsPrimaryDisplayHdrEnabled())
        ? Primary_Dim_Alpha
        : Primary_HDR_Dim_Alpha
}

GetActiveExtraDimAlpha() {
    priIdx := MonitorGetPrimary()
    maxAlpha := 0
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx) {
            maxAlpha := Max(maxAlpha, GetEffectiveExtraMonAlpha(A_Index))
        }
    }
    return maxAlpha
}

GetPrimaryTimeoutSeconds(ctx := "") {
    global Primary_SDR_Desktop_Sec, Primary_SDR_Normal_Sec, Primary_SDR_Comp_Sec, Primary_SDR_Paused_Sec
    global Primary_HDR_Desktop_Sec, Primary_HDR_Normal_Sec, Primary_HDR_Comp_Sec, Primary_HDR_Paused_Sec
    global OLED_HDR_SDR_Mode_Enabled

    if (ctx = "") {
        ctx := GetPrimaryContext()
    }
    presetSec := GetPresetValue("m1Sec")
    if (presetSec > 0 && ctx != "movie_paused") {
        return presetSec
    }
    useHdr := OLED_HDR_SDR_Mode_Enabled && IsPrimaryDisplayHdrEnabled()

    switch ctx {
        case "comp_game":
            return useHdr ? Primary_HDR_Comp_Sec : Primary_SDR_Comp_Sec
        case "normal_game":
            return useHdr ? Primary_HDR_Normal_Sec : Primary_SDR_Normal_Sec
        case "movie_paused":
            return useHdr ? Primary_HDR_Paused_Sec : Primary_SDR_Paused_Sec
        default:
            return useHdr ? Primary_HDR_Desktop_Sec : Primary_SDR_Desktop_Sec
    }
}

GetExtraTimeoutSeconds(ctx := "") {
    global Extra_SDR_Desktop_Sec, Extra_SDR_Normal_Sec, Extra_SDR_Comp_Sec, Extra_SDR_Paused_Sec
    global Extra_HDR_Desktop_Sec, Extra_HDR_Normal_Sec, Extra_HDR_Comp_Sec, Extra_HDR_Paused_Sec
    global Extra_HDR_SDR_Mode_Enabled

    if (ctx = "") {
        ctx := GetExtraContext()
    }
    useHdr := Extra_HDR_SDR_Mode_Enabled && IsAnyExtraDisplayHdrEnabled()

    switch ctx {
        case "comp_game":
            return useHdr ? Extra_HDR_Comp_Sec : Extra_SDR_Comp_Sec
        case "normal_game":
            return useHdr ? Extra_HDR_Normal_Sec : Extra_SDR_Normal_Sec
        case "movie_paused":
            return useHdr ? Extra_HDR_Paused_Sec : Extra_SDR_Paused_Sec
        default:
            return useHdr ? Extra_HDR_Desktop_Sec : Extra_SDR_Desktop_Sec
    }
}
