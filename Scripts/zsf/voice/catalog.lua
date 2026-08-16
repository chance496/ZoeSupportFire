local Catalog = {}

Catalog.sound_root = "/Game/Mods/ZoeSupportFire/Voice/Lines/"
Catalog.attenuation_package =
    "/Game/Mods/ZoeSupportFire/Voice/SA_ZoeVoice"
Catalog.attenuation_object = Catalog.attenuation_package .. ".SA_ZoeVoice"
Catalog.global_cooldown_seconds = 5.5
Catalog.busy_fallback_seconds = 10.0
Catalog.low_hp_threshold = 0.30
Catalog.low_hp_rearm_threshold = 0.65
Catalog.combat_end_delay_seconds = 3.0
Catalog.combat_taunt_min_seconds = 30.0
Catalog.combat_taunt_max_seconds = 45.0
Catalog.idle_delay_seconds = 15.0
Catalog.idle_repeat_seconds = 45.0
Catalog.idle_movement_threshold = 25.0
Catalog.idle_rotation_threshold = 3.0
Catalog.expected_line_count = 45

-- Only events backed by user-supplied recordings are enabled. Adding an event
-- here without its SoundWaves would turn a normal gameplay transition into a
-- predictable asset-load warning.
Catalog.event_order = {
    "summon",
    "combat_start",
    "combat_taunt",
    "missile_salvo",
    "dodge_counter",
    "hurt",
    "low_hp",
    "combat_end",
    "helicopter_boarding",
    "region_rayne_tower",
    "region_1st",
    "region_pallover",
    "region_oil",
    "idle",
    "fishing_start",
    "capture_success",
    "capture_fail",
}

Catalog.events = {
    summon = {
        priority = 100,
        cooldown_seconds = 0,
        lines = {
            {
                id = "summon_01",
                text = "사람을 팰로 취급하다니, 제정신이 아니야?",
            },
            {
                id = "summon_02",
                text = "흥, 네가 부르니까 와 준 것뿐이야.",
            },
            {
                id = "summon_03",
                text = "또 나 없으면 아무것도 못 하지?",
            },
            {
                id = "summon_04",
                text = "자, 조이 님이 도와줄 테니 잘 따라와.",
            },
        },
    },
    combat_start = {
        priority = 60,
        cooldown_seconds = 15,
        lines = {
            {
                id = "combat_start_01",
                text = "어라, 저게 상대야? 금방 끝나겠네.",
            },
            {
                id = "combat_start_02",
                text = "내 뒤에 있어. 딱히 걱정돼서는 아니거든.",
            },
            {
                id = "combat_start_03",
                text = "후회하기 전에 도망가는 게 좋을 텐데?",
            },
        },
    },
    combat_taunt = {
        priority = 20,
        cooldown_seconds = 25,
        lines = {
            {
                id = "combat_taunt_01",
                text = "가만있어, 조준하기 귀찮잖아!",
            },
            {
                id = "combat_taunt_02",
                text = "이것도 못 피하네? 너무 쉽잖아.",
            },
        },
    },
    missile_salvo = {
        priority = 85,
        cooldown_seconds = 12,
        lines = {
            {
                id = "missile_salvo_01",
                text = "네 발이면 충분하지? 발사!",
            },
            {
                id = "missile_salvo_02",
                text = "특별히 화려하게 끝내 줄게!",
            },
            {
                id = "missile_salvo_03",
                text = "피할 수 있으면 피해 봐. 미사일 간다!",
            },
            {
                id = "missile_salvo_04",
                text = "조이 님의 필살기, 똑똑히 봐!",
            },
        },
    },
    dodge_counter = {
        priority = 90,
        cooldown_seconds = 8,
        lines = {
            {
                id = "dodge_counter_01",
                text = "느려! 그걸 맞을 줄 알았어?",
            },
            {
                id = "dodge_counter_02",
                text = "아슬아슬했네... 네 걱정은 아니야!",
            },
            {
                id = "dodge_counter_03",
                text = "흥, 그 정도로 날 잡겠다고?",
            },
            {
                id = "dodge_counter_04",
                text = "빈틈 찾았다. 이번엔 내 차례야!",
            },
        },
    },
    hurt = {
        priority = 70,
        cooldown_seconds = 12,
        lines = {
            {
                id = "hurt_01",
                text = "앗! 방금 건 조금 아팠잖아!",
            },
            {
                id = "hurt_02",
                text = "치사하게 기습이나 하고!",
            },
        },
    },
    low_hp = {
        priority = 80,
        cooldown_seconds = 30,
        lines = {
            {
                id = "low_hp_01",
                text = "잠깐, 조금만 진지하게 가자.",
            },
            {
                id = "low_hp_02",
                text = "아직 안 끝났어. 멋대로 걱정하지 마.",
            },
        },
    },
    combat_end = {
        priority = 40,
        cooldown_seconds = 15,
        lines = {
            {
                id = "combat_end_01",
                text = "벌써 끝이야? 시시하네.",
            },
            {
                id = "combat_end_02",
                text = "봤지? 역시 나 없으면 안 된다니까.",
            },
        },
    },
    helicopter_boarding = {
        priority = 95,
        cooldown_seconds = 0,
        lines = {
            { id = "helicopter_boarding_01", text = "헬기 탑승 대사 1" },
            { id = "helicopter_boarding_02", text = "헬기 탑승 대사 2" },
            { id = "helicopter_boarding_03", text = "헬기 탑승 대사 3" },
            { id = "helicopter_boarding_04", text = "헬기 탑승 대사 4" },
        },
    },
    region_rayne_tower = {
        priority = 1000,
        cooldown_seconds = 0,
        lines = {
            {
                id = "region_rayne_tower_03",
                text = "설마 또 나랑 싸우러 온 건 아니지? 정말 취향 한번 이상하네.",
            },
        },
    },
    region_1st = {
        priority = 1000,
        cooldown_seconds = 0,
        lines = {
            { id = "region_1st_01", text = "제1사냥금지구역 진입 대사" },
        },
    },
    region_pallover = {
        priority = 1000,
        cooldown_seconds = 0,
        lines = {
            { id = "region_pallover_01", text = "팰애호단체 탑 진입 대사" },
        },
    },
    region_oil = {
        priority = 1000,
        cooldown_seconds = 0,
        lines = {
            { id = "region_oil_01", text = "밀렵단 시추 시설 진입 대사" },
        },
    },
    idle = {
        priority = 5,
        cooldown_seconds = 15,
        lines = {
            { id = "idle_01", text = "대기 대사 1" },
            { id = "idle_02", text = "대기 대사 2" },
            { id = "idle_03", text = "대기 대사 3" },
            { id = "idle_04", text = "대기 대사 4" },
        },
    },
    fishing_start = {
        priority = 55,
        cooldown_seconds = 2,
        lines = {
            { id = "fishing_start_01", text = "낚시 시작 대사 1" },
            { id = "fishing_start_02", text = "낚시 시작 대사 2" },
            { id = "fishing_start_03", text = "낚시 시작 대사 3" },
            { id = "fishing_start_04", text = "낚시 시작 대사 4" },
        },
    },
    capture_success = {
        priority = 75,
        cooldown_seconds = 1,
        lines = {
            { id = "capture_success_01", text = "팰 포획 성공 대사 1" },
            { id = "capture_success_02", text = "팰 포획 성공 대사 2" },
            { id = "capture_success_03", text = "팰 포획 성공 대사 3" },
        },
    },
    capture_fail = {
        priority = 75,
        cooldown_seconds = 1,
        lines = {
            { id = "capture_fail_01", text = "팰 포획 실패 대사 1" },
            { id = "capture_fail_02", text = "팰 포획 실패 대사 2" },
            { id = "capture_fail_03", text = "팰 포획 실패 대사 3" },
        },
    },
}

-- APalRegionAreaTriggerBase::OnOverlap is the same native boundary that drives
-- the stock area-name presentation. Region voice therefore follows the game's
-- authored trigger volumes instead of maintaining a second set of coordinates.
Catalog.region_rows = {
    Tower_Grass = {
        event = "region_rayne_tower",
        once_key = "region_rayne_tower",
    },
    Tower_Forest = {
        event = "region_pallover",
        once_key = "region_pallover",
    },
    Preserve_001 = {
        event = "region_1st",
        once_key = "region_1st",
    },
    Oilrig_001 = {
        event = "region_oil",
        once_key = "region_oil",
    },
    Oilrig_002 = {
        event = "region_oil",
        once_key = "region_oil",
    },
    Oilrig_003 = {
        event = "region_oil",
        once_key = "region_oil",
    },
}

function Catalog.sound_package(line_id)
    return Catalog.sound_root .. "SW_Zoe_" .. tostring(line_id)
end

function Catalog.sound_object(line_id)
    local package = Catalog.sound_package(line_id)
    return package .. ".SW_Zoe_" .. tostring(line_id)
end

function Catalog.sound_filename(line_id)
    return "SW_Zoe_" .. tostring(line_id) .. ".wav"
end

return Catalog
