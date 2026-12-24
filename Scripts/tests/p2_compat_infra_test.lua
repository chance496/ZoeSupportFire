package.path = "./?.lua;./?/init.lua;" .. package.path

local UE = require("zsf.ue")
local VoiceDirector = require("zsf.voice.director")

local logger = {
    emit = function() end,
    result = function() end,
    is_enabled = function() return false end,
}

local function fixture()
    local root = {
        active = true,
        zoe = { deployment_active = true },
        external_active = false,
    }
    function root:is_external_voice_active()
        return self.external_active
    end
    local director = VoiceDirector.new(root, UE.new({}), logger)
    director.active = true
    local facial = { talking = true, stops = 0, probes = 0 }
    function facial:IsValid()
        self.probes = self.probes + 1
        return true
    end
    function facial:StopNPCTalkMouth()
        self.stops = self.stops + 1
        self.talking = false
    end
    local audio = { stops = 0 }
    function audio:IsValid() return true end
    function audio:Stop() self.stops = self.stops + 1 end
    director.current_facial, director.current_audio = facial, audio
    return root, director, facial, audio
end

local function assert_released(director, audio)
    assert(audio.stops == 1, "takeover must still stop our own audio")
    assert(director.current_audio == nil, "our audio reference was retained")
    assert(director.current_facial == nil, "our facial reference was retained")
end

-- The framework and this director address the same Zoe facial component.
-- Its first line may already have started before our next observation runs.
do
    local root, director, facial, audio = fixture()
    root.external_active = true
    local _, result = director:begin_observation({}, "compat_external_takeover")
    assert(result.code == "voice_external_pack_active")
    assert(facial.talking == true and facial.stops == 0,
        "built-in cleanup closed the external voice pack's talking mouth")
    assert(facial.probes == 0, "takeover must release the foreign-owned facial untouched")
    assert_released(director, audio)
end

-- Teardown/user disable can beat the next observation after pack activation.
do
    local root, director, facial, audio = fixture()
    root.external_active = true
    assert(director:clear("compat_clear_after_takeover").ok)
    assert(facial.talking == true and facial.stops == 0,
        "teardown closed the external voice pack's talking mouth")
    assert_released(director, audio)
end

-- Ordinary completion retains the existing audio and facial cleanup.
for _, has_framework_api in ipairs({ true, false }) do
    local root, director, facial, audio = fixture()
    if not has_framework_api then root.is_external_voice_active = nil end
    director:stop_current("compat_builtin_completion")
    assert(facial.talking == false and facial.stops == 1,
        "built-in playback must still close its mouth when no pack owns it")
    assert_released(director, audio)
end

io.write("p2_compat_infra_test: PASS\n")
