; ==============================================================================
; Sounds.ahk  -  Built-in synthesized tones, Windows sounds and the dim / wake sound notifications
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (9):
;   GetSoundVolumePercent, GetSoundGainFactor, GetSoundChoices, NormalizeSoundName, BuildSoftTones,
;   ScaleWavBufferGain, PlaySoundByName, NotifyDimEvent, NotifyWakeEvent
; ==============================================================================

GetSoundVolumePercent(step := "") {
    global Sound_Volume_Step
    if (step = "") {
        step := Sound_Volume_Step
    }
    step := Max(0, Min(3, Integer(step)))
    ; 4 discrete click steps (0..3): 0 = mute, 1 = quiet (15%), 2 = medium (45%), 3 = full (100%)
    static levels := [0, 15, 45, 100]
    return levels[step + 1]
}

GetSoundGainFactor(step := "") {
    return GetSoundVolumePercent(step) / 100.0
}

GetSoundChoices() {
    return ["None", "Soft Chime", "Gentle Bell", "Glass Drop", "Calm Rise", "Calm Fall", "Windows Default", "Windows Notify", "Windows Ding"]
}

NormalizeSoundName(name) {
    static legacy := Map("Chime", "Soft Chime", "Ding", "Gentle Bell", "Alert", "Windows Default", "Chord", "Calm Rise")
    if legacy.Has(name) {
        return legacy[name]
    }
    for choice in GetSoundChoices() {
        if (choice = name) {
            return name
        }
    }
    return "None"
}

; Builds a soft, bell-like tone sequence as an in-memory WAV: sine + quiet overtone, fast attack, smooth decay.
; notes = [[frequencyHz, startSec, lengthSec], ...]
BuildSoftTones(notes, volume := 0.30) {
    rate := 22050
    total := 0.0
    for n in notes {
        total := Max(total, n[2] + n[3])
    }
    sampleCount := Integer(total * rate)
    dataBytes := sampleCount * 2
    buf := Buffer(44 + dataBytes, 0)
    NumPut("UInt", 0x46464952, buf, 0)             ; "RIFF"
    NumPut("UInt", 36 + dataBytes, buf, 4)
    NumPut("UInt", 0x45564157, buf, 8)             ; "WAVE"
    NumPut("UInt", 0x20746D66, buf, 12)            ; "fmt "
    NumPut("UInt", 16, buf, 16)
    NumPut("UShort", 1, buf, 20)                   ; PCM
    NumPut("UShort", 1, buf, 22)                   ; mono
    NumPut("UInt", rate, buf, 24)
    NumPut("UInt", rate * 2, buf, 28)
    NumPut("UShort", 2, buf, 32)
    NumPut("UShort", 16, buf, 34)
    NumPut("UInt", 0x61746164, buf, 36)            ; "data"
    NumPut("UInt", dataBytes, buf, 40)
    twoPi := 6.283185307179586
    Loop sampleCount {
        t := (A_Index - 1) / rate
        s := 0.0
        for n in notes {
            dt := t - n[2]
            if (dt < 0 || dt > n[3]) {
                continue
            }
            envelope := Min(1.0, dt / 0.012) * Exp(-4.5 * dt / n[3]) * Min(1.0, (n[3] - dt) / 0.03)
            s += (Sin(twoPi * n[1] * dt) + 0.25 * Sin(twoPi * n[1] * 2 * dt)) * envelope
        }
        NumPut("Short", Round(Max(-1.0, Min(1.0, s * volume)) * 32767), buf, 44 + (A_Index - 1) * 2)
    }
    return buf
}

; Scales 16-bit PCM sample amplitude in a copy of a WAV buffer by gain (0.0..1.0) without mutating the cached source
ScaleWavBufferGain(srcBuf, gain) {
    gain := Max(0.0, Min(1.0, gain))
    out := Buffer(srcBuf.Size, 0)
    DllCall("RtlMoveMemory", "Ptr", out.Ptr, "Ptr", srcBuf.Ptr, "UPtr", srcBuf.Size)
    if (out.Size < 44 || NumGet(out, 0, "UInt") != 0x46464952 || NumGet(out, 8, "UInt") != 0x45564157) {
        return out
    }
    audioFormat := 0
    bitsPerSample := 0
    dataOff := 0
    dataBytes := 0
    pos := 12
    while (pos + 8 <= out.Size) {
        chunkId := NumGet(out, pos, "UInt")
        chunkSize := NumGet(out, pos + 4, "UInt")
        if (chunkId = 0x20746D66 && pos + 24 <= out.Size) {
            audioFormat := NumGet(out, pos + 8, "UShort")
            bitsPerSample := NumGet(out, pos + 22, "UShort")
        } else if (chunkId = 0x61746164) {
            dataOff := pos + 8
            dataBytes := Min(chunkSize, out.Size - dataOff)
        }
        pos += 8 + chunkSize + (chunkSize & 1)
    }
    if (audioFormat = 1 && bitsPerSample = 16 && dataOff > 0 && dataBytes >= 2) {
        sampleCount := dataBytes // 2
        Loop sampleCount {
            off := dataOff + (A_Index - 1) * 2
            sample := NumGet(out, off, "Short")
            scaled := Round(Max(-32768, Min(32767, sample * gain)))
            NumPut("Short", scaled, out, off)
        }
    }
    return out
}

PlaySoundByName(name) {
    static cache := Map(), lastScaledBuf := ""
    name := NormalizeSoundName(name)
    if (name = "None") {
        return
    }
    volPct := GetSoundVolumePercent()
    if (volPct <= 0) {
        return
    }
    gain := GetSoundGainFactor()

    if (name = "Windows Default") {
        DllCall("MessageBeep", "UInt", 0)
        return
    }
    if !cache.Has(name) {
        switch name {
            case "Windows Notify":
                wav := A_WinDir "\Media\Windows Notify System Generic.wav"
                if FileExist(wav) {
                    try cache[name] := FileRead(wav, "RAW")
                }
                if !cache.Has(name) {
                    DllCall("MessageBeep", "UInt", 0x40)
                    return
                }
            case "Windows Ding":
                wav := A_WinDir "\Media\Windows Ding.wav"
                if FileExist(wav) {
                    try cache[name] := FileRead(wav, "RAW")
                }
                if !cache.Has(name) {
                    DllCall("MessageBeep", "UInt", 0x30)
                    return
                }
            case "Soft Chime":
                cache[name] := BuildSoftTones([[880, 0, 0.7], [1318.5, 0.14, 0.9]])
            case "Gentle Bell":
                cache[name] := BuildSoftTones([[659.3, 0, 1.2]])
            case "Glass Drop":
                cache[name] := BuildSoftTones([[1396.9, 0, 0.5]])
            case "Calm Rise":
                cache[name] := BuildSoftTones([[523.3, 0, 0.6], [659.3, 0.15, 0.6], [784, 0.30, 0.9]])
            case "Calm Fall":
                cache[name] := BuildSoftTones([[784, 0, 0.6], [659.3, 0.15, 0.6], [523.3, 0.30, 0.9]])
            default:
                return
        }
    }
    lastScaledBuf := ScaleWavBufferGain(cache[name], gain)
    ; SND_MEMORY | SND_ASYNC | SND_NODEFAULT - keep lastScaledBuf alive while playing asynchronously
    DllCall("winmm\PlaySoundW", "Ptr", lastScaledBuf, "Ptr", 0, "UInt", 0x7)
}
NotifyDimEvent() {
    global Dim_Sound_Enabled, Dim_Sound_Name
    static lastTick := 0
    if (Dim_Sound_Enabled && (A_TickCount - lastTick) > 1000) {
        lastTick := A_TickCount
        PlaySoundByName(Dim_Sound_Name)
    }
}

NotifyWakeEvent() {
    global Wake_Sound_Enabled, Wake_Sound_Name
    static lastTick := 0
    if (Wake_Sound_Enabled && (A_TickCount - lastTick) > 1000) {
        lastTick := A_TickCount
        PlaySoundByName(Wake_Sound_Name)
    }
}
