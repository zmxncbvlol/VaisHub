--[[
    BBS HUB  ·  ST : Blockade Battlefront
    UI: Rayfield Gen2
    Tabs: 자동 / 전투 / ESP / 플레이어 / 텔레포트 / 정보
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local TeleportService = game:GetService("TeleportService")
local StatsService = game:GetService("Stats")
local TweenService = game:GetService("TweenService")
local VIM = game:GetService("VirtualInputManager")

local LP = Players.LocalPlayer
local Camera = workspace.CurrentCamera

-- 이전 실행 정리 ------------------------------------------------------------
if getgenv().__BBS_HUB and type(getgenv().__BBS_HUB) == "table" then
    pcall(function() getgenv().__BBS_HUB.stop() end)
end

local Hub = {
    conns = {},
    flags = {},
    targets = {},
    esp = {},
    drawings = {},
    stopped = false,
}
getgenv().__BBS_HUB = Hub

-- 미리 require (메인 스레드에서).
-- 이후 Heartbeat/task.spawn 스레드에서 require를 하면
-- Instance 접근 권한(Plugin capability)이 사라져 UI Set이 실패한다.
local QuestClientMod = (function()
    local m = RS:FindFirstChild("QuestClient")
    if not m then return nil end
    local ok, q = pcall(require, m)
    if ok and type(q) == "table" then return q end
    return nil
end)()

local MissionCatalogMod = (function()
    local m = RS:FindFirstChild("MissionCatalog")
    if not m then return nil end
    local ok, mod = pcall(require, m)
    if ok and type(mod) == "table" then return mod end
    return nil
end)()

local function track(c)
    table.insert(Hub.conns, c)
    return c
end

-- 공용 헬퍼 -----------------------------------------------------------------
local function getChar()
    local ch = LP.Character
    if ch and ch:FindFirstChildOfClass("Humanoid") then return ch end
    return nil
end

local function getHRP()
    local ch = getChar()
    return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
    local ch = getChar()
    return ch and ch:FindFirstChildOfClass("Humanoid")
end

local function isEnemyModel(model)
    if not model or model == LP.Character then return false end
    if Players:GetPlayerFromCharacter(model) then return false end
    local hum = model:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return false end
    local parent = model.Parent
    if not parent then return false end
    if parent == workspace then return true end
    if parent.Name == "Living" or parent.Name == "AstroBodys" or parent.Name == "Toilet" then return true end
    return false
end

local function collectTargets()
    local list = {}
    local function push(model)
        if isEnemyModel(model) then
            local hum = model:FindFirstChildOfClass("Humanoid")
            local root = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
            if hum and root then
                table.insert(list, { model = model, hum = hum, root = root })
            end
        end
    end
    local living = workspace:FindFirstChild("Living")
    if living then
        for _, c in ipairs(living:GetChildren()) do push(c) end
    end
    for _, c in ipairs(workspace:GetChildren()) do
        if c:IsA("Model") then push(c) end
    end
    return list
end

-- Rayfield ------------------------------------------------------------------
local okLoad, Rayfield = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/gen2"))()
end)
if not okLoad or not Rayfield then
    return warn("Rayfield Gen2 로드 실패: " .. tostring(Rayfield))
end

local window = Rayfield:CreateWindow({
    name = "BBS Hub",
    subtitle = "ST : Blockade Battlefront",
    sidebarLayout = true,
    configuration = {
        autoSave = true,
        autoLoad = true,
        fileName = "BBS_Hub_Config",
    },
})

-- 상태 저장 ----------------------------------------------------------------
local S = Hub.flags

-- 잠수 올인원(autoQuest)이 켜지면 개별 토글과 상관없이 아래 기능을 강제로 켠다.
local function feature(key)
    return S.autoQuest == true or S[key] == true
end

-- 보상 자동 수령은 기본 ON (autoClaim == nil 을 켜짐으로 취급)
local function claimOn()
    return S.autoQuest == true or S.autoClaim ~= false
end

-- Rayfield UI 갱신 헬퍼: 한 항목이 실패해도 루프가 죽지 않게 pcall.
local uiDebug = { statOk = 0, statErr = 0, textOk = 0, textErr = 0, lastErr = nil, lastTextErr = nil }
Hub._uiDebug = uiDebug

local function statSet(stat, value)
    if type(value) ~= "number" or value ~= value then return end
    local ok, err = pcall(function() stat:Set(value) end)
    if ok then
        uiDebug.statOk += 1
    else
        uiDebug.statErr += 1
        uiDebug.lastErr = tostring(err)
    end
end

local function textSet(obj, text)
    if type(text) ~= "string" then text = tostring(text) end
    local ok, err = pcall(function() obj:Set(text) end)
    if ok then
        uiDebug.textOk += 1
    else
        uiDebug.textErr += 1
        uiDebug.lastTextErr = tostring(err)
    end
end

local mouseOverGui

-- 평타: 게임 M1Script가 마우스 클릭 시 보내는 것과 같은 LMB 리모트를 직접 전송 --
local function fireM1()
    local ch = getChar()
    if not ch then return false end
    if ch:FindFirstChild("UpingMech") or ch:FindFirstChildOfClass("Tool") then return false end
    local cf = ch:FindFirstChild("CooldownFolder")
    if not cf or not cf:FindFirstChild("ActiveM1") then return false end
    local lmbActive = cf:FindFirstChild("LMBActive")
    if (lmbActive and lmbActive.Value == true) or cf.ActiveM1.Value == true then return false end
    local chief = LP.PlayerGui:FindFirstChild("ForChiefScientist")
    if chief and chief.Enabled then return false end
    local lmb = RS:FindFirstChild("LMB")
    if not lmb then return false end
    lmb:FireServer()
    return true
end

local function doM1()
    if S.directM1 ~= false then
        return fireM1()
    end
    if S.guiSafe ~= false and mouseOverGui and mouseOverGui() then return false end
    if mouse1click then
        pcall(mouse1click)
        return true
    end
    return false
end

Hub.fireM1 = fireM1
Hub.doM1 = doM1

-- 자동 ----------------------------------------------------------------------
local autoTab = window:CreateTab({ name = "자동", icon = 93364949241311 })
autoTab:CreateSection({ name = "라운드" })

autoTab:CreateToggle({
    name = "자동 레디",
    description = "준비 페이즈 시작 후 25초 뒤 GetReadyRemote(\"1\", true) 1회 전송. ChrGUI가 열리면 \"2\"도 전송.",
    value = false,
    callback = function(v)
        S.autoReady = v
    end,
})

autoTab:CreateToggle({
    name = "자동 스킵 웨이브",
    description = "게임 자체 설정(SetSettingAutoSkipWave)을 켠다.",
    value = false,
    callback = function(v)
        S.autoSkip = v
        pcall(function()
            RS.SetSettingAutoSkipWave:FireServer(v)
        end)
    end,
})

autoTab:CreateButton({
    name = "지금 바로 웨이브 스킵",
    callback = function()
        pcall(function() RS.SkipWave:FireServer() end)
        window:Toast({ title = "스킵 전송", content = "SkipWave:FireServer()" })
    end,
})

autoTab:CreateSection({ name = "투표" })

local voteRaw = {}

local voteKo = {
    Normal = "노말 (보통 난이도)",
    Hard = "하드 (어려움)",
    VeryHard = "베리 하드 (매우 어려움)",
    Insane = "인세인 (미침)",
    Nightmare = "나이트메어 (악몽)",
    ThunderStorm = "썬더스톰 (뇌우)",
    RestartGame = "게임 재시작 투표",
    BossRush = "보스 러시",
    Zombie = "좀비",
    Custom = "커스텀 (사용자 지정)",
    Christmas = "크리스마스",
    NoLightInTheSky = "하늘에 빛 없음",
    Hell = "헬 (지옥)",
    DarkDimension = "다크 디멘션 (어둠 차원)",
    Astro = "아스트로",
    AstroV2 = "아스트로 V2",
    ZombieV2 = "좀비 V2",
    ["100MVisit"] = "1억 방문 기념",
    BattleArmorAct1 = "배틀 아머 Act 1",
    Soundwave = "사운드웨이브",
    Halloween = "핼로윈",
}

-- 실제로 투표 가능한 모드만 (VoteScreen 카드가 만들어지는 17종)
local VOTABLE_MODES = {
    "Normal", "Hard", "VeryHard", "Insane", "Nightmare", "BossRush", "ThunderStorm",
    "Zombie", "Christmas", "Hell", "DarkDimension", "Astro", "AstroV2", "ZombieV2",
    "BattleArmorAct1", "Soundwave", "Halloween",
}

local voteOptions = {}
do
    local voteFolder = workspace:FindFirstChild("Vote")
    for _, name in ipairs(VOTABLE_MODES) do
        if voteFolder and voteFolder:FindFirstChild(name) then
            table.insert(voteOptions, name)
        end
    end
    if #voteOptions == 0 then
        for _, name in ipairs(VOTABLE_MODES) do
            table.insert(voteOptions, name)
        end
    end
end

local voteLabels = {}
for i, raw in ipairs(voteOptions) do
    local label = voteKo[raw] and (voteKo[raw] .. " · " .. raw) or raw
    voteLabels[i] = label
    voteRaw[label] = raw
end

-- 기본값: 노말 (투표 가능한 모드). 이전 기본값 100MVisit 은 투표 카드가 없어서 제외.
local defaultVote = voteRaw["노말 (보통 난이도) · Normal"] and "Normal" or voteOptions[1]
local defaultVoteLabel = voteKo[defaultVote] and (voteKo[defaultVote] .. " · " .. defaultVote) or defaultVote
S.voteMode = defaultVote

autoTab:CreateDropdown({
    name = "투표할 모드 (한국어)",
    description = "실제로 투표 가능한 모드만 표시. 서버엔 원래 이름으로 전송.",
    options = voteLabels,
    value = defaultVoteLabel,
    callback = function(v)
        S.voteMode = voteRaw[v] or v
    end,
})

-- 투표 UI(Play.Main 또는 Play.VoteScreen)가 실제로 떠 있을 때만 투표를 보낸다.
local function isVoteCardVisible(mode)
    local play = LP.PlayerGui:FindFirstChild("Play")
    if not (play and play.Enabled) then return false end
    local voteFolder = workspace:FindFirstChild("Vote")
    if not (voteFolder and voteFolder:FindFirstChild(mode)) then return false end

    local main = play:FindFirstChild("Main")
    if main and main:IsA("GuiObject") and main.Visible and main:FindFirstChild(mode) then
        return true
    end

    local vs = play:FindFirstChild("VoteScreen")
    if vs and vs:IsA("GuiObject") and vs.Visible then
        local panel = vs:FindFirstChild("Panel")
        local cards = panel and panel:FindFirstChild("Cards")
        if cards and cards:FindFirstChild(mode) then
            return true
        end
    end
    return false
end

Hub.isVoteCardVisible = isVoteCardVisible

autoTab:CreateToggle({
    name = "자동 투표",
    description = "투표 화면이 떠 있을 때만 1.5초 간격으로 Vote:FireServer(선택 모드).",
    value = false,
    callback = function(v)
        S.autoVote = v
    end,
})

autoTab:CreateSection({ name = "홀드아웃 (Invasion Holdout)" })

autoTab:CreateToggle({
    name = "홀드아웃 자동 파밍",
    description = "AstroV2 자동 투표·레디 → 900초 동안 고지대 4개 코너 회피 비행(체력 고정) → 타이머 0초 전 맵 중앙 초록 원으로 이동해 10초 추가 생존 → 결과 확인 후 반복. 기본 OFF.",
    value = false,
    callback = function(v)
        S.holdoutFarm = v
    end,
})

local statHoldoutRounds = autoTab:CreateStat({ name = "완료 라운드", value = 0 })
local statHoldoutTokens = autoTab:CreateStat({ name = "획득 Astro Token", value = 0 })
local statHoldoutTimer = autoTab:CreateStat({ name = "남은 타이머", value = 0 })
local holdoutInfoText = autoTab:CreateText({ name = "홀드아웃 상태", text = "OFF" })

autoTab:CreateSection({ name = "기타" })

autoTab:CreateToggle({
    name = "안티 AFK",
    value = true,
    callback = function(v)
        S.antiAfk = v
    end,
})

-- 전투 ----------------------------------------------------------------------
local combatTab = window:CreateTab({ name = "전투", icon = 84750991656135 })
combatTab:CreateSection({ name = "에임" })

combatTab:CreateToggle({
    name = "에임 어시스트",
    description = "FOV 안의 가장 가까운 적에게 카메라를 부드럽게 고정.",
    value = false,
    callback = function(v)
        S.aim = v
    end,
})

combatTab:CreateToggle({
    name = "머리 조준",
    value = true,
    callback = function(v)
        S.aimHead = v
    end,
})

combatTab:CreateSlider({
    name = "FOV",
    flag = "AimFovDeg",
    range = { 10, 360 },
    increment = 5,
    value = 90,
    suffix = "°",
    callback = function(v)
        S.aimFov = v
    end,
})

combatTab:CreateSlider({
    name = "부드러움",
    range = { 0, 100 },
    increment = 1,
    value = 35,
    suffix = "%",
    callback = function(v)
        S.aimSmooth = v
    end,
})

combatTab:CreateToggle({
    name = "자동 사격",
    description = "조준 대상이 FOV 안에 있으면 마우스 왼쪽 클릭.",
    value = false,
    callback = function(v)
        S.autoShoot = v
    end,
})

combatTab:CreateToggle({
    name = "FOV 원 표시",
    flag = "FovCircleToggle",
    value = true,
    callback = function(v)
        S.fovCircle = v
    end,
})

-- ESP -----------------------------------------------------------------------
local espTab = window:CreateTab({ name = "ESP", icon = 100604009889706 })
espTab:CreateSection({ name = "적" })

espTab:CreateToggle({
    name = "적 ESP",
    value = false,
    callback = function(v)
        S.espEnemy = v
        if not v then
            for model, obj in pairs(Hub.esp) do
                pcall(function()
                    if obj.hl then obj.hl:Destroy() end
                    if obj.bb then obj.bb:Destroy() end
                end)
                Hub.esp[model] = nil
            end
        end
    end,
})

espTab:CreateToggle({
    name = "체력 / 거리 표시",
    value = true,
    callback = function(v)
        S.espInfo = v
    end,
})

espTab:CreateSlider({
    name = "최대 거리",
    range = { 50, 2000 },
    increment = 50,
    value = 600,
    suffix = "m",
    callback = function(v)
        S.espDist = v
    end,
})

espTab:CreateColorPicker({
    name = "적 색상",
    color = Color3.fromRGB(255, 70, 70),
    callback = function(color)
        S.espColor = color
    end,
})

-- 플레이어 ------------------------------------------------------------------
local playerTab = window:CreateTab({ name = "플레이어", icon = 85925158736685 })
playerTab:CreateSection({ name = "이동" })

playerTab:CreateSlider({
    name = "걷기 속도",
    range = { 16, 200 },
    increment = 1,
    value = 16,
    callback = function(v)
        local hum = getHumanoid()
        if hum then hum.WalkSpeed = v end
        S.walk = v
    end,
})

playerTab:CreateSlider({
    name = "점프력",
    range = { 50, 300 },
    increment = 5,
    value = 50,
    callback = function(v)
        local hum = getHumanoid()
        if hum then
            hum.UseJumpPower = true
            hum.JumpPower = v
        end
        S.jump = v
    end,
})

playerTab:CreateToggle({
    name = "플라이",
    value = false,
    callback = function(v)
        S.fly = v
    end,
})

playerTab:CreateSlider({
    name = "플라이 속도",
    range = { 20, 300 },
    increment = 5,
    value = 80,
    callback = function(v)
        S.flySpeed = v
    end,
})

playerTab:CreateSection({ name = "생존" })

playerTab:CreateToggle({
    name = "갓 모드",
    description = "체력이 HP 기준 이하가 되면 즉시 0으로 만들어 부활(다시 살아남) 판정을 유도.",
    value = false,
    callback = function(v)
        S.godMode = v
    end,
})

playerTab:CreateSlider({
    name = "HP 기준",
    description = "체력이 이 비율(%) 이하가 되면 즉시 HP를 0으로.",
    range = { 1, 100 },
    increment = 1,
    value = 99,
    suffix = "%",
    callback = function(v)
        S.godHp = v
    end,
})

playerTab:CreateToggle({
    name = "보이드 방지",
    description = "맵 아래로 떨어지면 마지막 안전 위치로 되돌림.",
    value = false,
    callback = function(v)
        S.antiVoid = v
    end,
})

playerTab:CreateToggle({
    name = "플링 방지",
    description = "비정상적으로 큰 속도(플링)를 즉시 0으로 리셋.",
    value = false,
    callback = function(v)
        S.antiFling = v
    end,
})

playerTab:CreateToggle({
    name = "자동 아이템 줍기",
    description = "주변 DroppedItems에 터치 판정을 보내 자동 획득 시도.",
    value = false,
    callback = function(v)
        S.autoPickup = v
    end,
})

playerTab:CreateSection({ name = "기타" })

playerTab:CreateToggle({
    name = "노클립",
    value = false,
    callback = function(v)
        S.noclip = v
    end,
})

playerTab:CreateToggle({
    name = "무한 점프",
    value = false,
    callback = function(v)
        S.infJump = v
    end,
})

playerTab:CreateToggle({
    name = "풀브라이트",
    value = false,
    callback = function(v)
        S.fullbright = v
        if v then
            S._bright = {
                Brightness = Lighting.Brightness,
                ClockTime = Lighting.ClockTime,
                FogEnd = Lighting.FogEnd,
                Ambient = Lighting.Ambient,
                OutdoorAmbient = Lighting.OutdoorAmbient,
            }
            Lighting.Brightness = 2
            Lighting.ClockTime = 14
            Lighting.FogEnd = 1e6
            Lighting.Ambient = Color3.fromRGB(178, 178, 178)
            Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
        elseif S._bright then
            Lighting.Brightness = S._bright.Brightness
            Lighting.ClockTime = S._bright.ClockTime
            Lighting.FogEnd = S._bright.FogEnd
            Lighting.Ambient = S._bright.Ambient
            Lighting.OutdoorAmbient = S._bright.OutdoorAmbient
            S._bright = nil
        end
    end,
})

-- 자동 사냥 ------------------------------------------------------------------
local function restoreMovement()
    local ch = getChar()
    if not ch then return false end
    local hum = ch:FindFirstChildOfClass("Humanoid")
    local hrp = ch:FindFirstChild("HumanoidRootPart")
    for _, d in ipairs(ch:GetDescendants()) do
        if d:IsA("BasePart") then d.Anchored = false end
    end
    if hum then
        hum.PlatformStand = false
        hum.Sit = false
        hum.AutoRotate = true
        if hum.WalkSpeed <= 0 then hum.WalkSpeed = S.walk or 16 end
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.Running) end)
    end
    if hrp then
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
    end
    return true
end

local farmTab = window:CreateTab({ name = "자동사냥", icon = 84750991656135 })
farmTab:CreateSection({ name = "Core Farm Settings" })

farmTab:CreateToggle({
    name = "자동 사냥",
    description = "주변 적을 자동으로 추적하고 공격.",
    value = false,
    callback = function(v)
        S.autoFarm = v
    end,
})

local FARM_MODES = {
    ["Tween (부드럽게 이동)"] = "tween",
    ["Teleport (즉시 이동)"] = "teleport",
}

farmTab:CreateDropdown({
    name = "이동 모드",
    description = "Tween은 부드럽게, Teleport는 순간이동.",
    options = { "Tween (부드럽게 이동)", "Teleport (즉시 이동)" },
    value = "Tween (부드럽게 이동)",
    callback = function(v)
        S.farmMode = FARM_MODES[v] or "tween"
    end,
})

farmTab:CreateSlider({
    name = "이동 속도",
    description = "적 사이를 이동하는 속도.",
    range = { 20, 300 },
    increment = 5,
    value = 100,
    callback = function(v)
        S.farmSpeed = v
    end,
})

farmTab:CreateToggle({
    name = "평타 신호 직접 전송",
    description = "마우스 클릭 대신 게임 M1과 같은 LMB 리모트를 보냄. GUI 클릭 간섭 없음.",
    value = true,
    callback = function(v)
        S.directM1 = v
    end,
})

farmTab:CreateSection({ name = "Skill Keybinds" })

farmTab:CreateDropdown({
    name = "자동 스킬 키",
    description = "전투 중 자동으로 누를 키. 전체(All)는 모든 키를 순서대로 누름.",
    options = { "전체 (All)", "Q", "E", "R", "T", "Y", "F", "G", "H", "Z", "X", "C", "V", "B" },
    value = "전체 (All)",
    callback = function(v)
        S.skillKey = (v == "전체 (All)") and "ALL" or v
    end,
})

farmTab:CreateToggle({
    name = "자동 스킬 사용",
    description = "선택한 스킬 키를 계속 누름.",
    value = false,
    callback = function(v)
        S.autoSkills = v
    end,
})

farmTab:CreateToggle({
    name = "자동 사냥과 스킬 연동",
    description = "자동 사냥이 적을 추적 중일 때만 스킬을 누름.",
    value = false,
    callback = function(v)
        S.syncSkills = v
    end,
})

farmTab:CreateButton({
    name = "캐릭터 이동 복구",
    description = "캐릭터가 끼이거나 얼었을 때 고정 해제.",
    callback = function()
        local ok = restoreMovement()
        window:Toast({ title = ok and "이동 복구 완료" or "캐릭터 없음", content = ok and "고정 해제 / 속도 초기화" or "" })
    end,
})

-- 자동 퀘스트 ----------------------------------------------------------------
local questTab = window:CreateTab({ name = "자동퀘스트", icon = 93364949241311 })
questTab:CreateSection({ name = "잠수 자동 퀘스트" })

questTab:CreateToggle({
    name = "잠수 올인원",
    description = "자동 레디·투표·사냥·스킬·갓모드·보이드/플링 방지·아이템 줍기·안티 AFK·보상 수령을 한 번에 켬.",
    value = false,
    callback = function(v)
        S.autoQuest = v
        S.autoCharQuest = v
        window:Toast({
            title = v and "잠수 올인원 ON" or "잠수 올인원 OFF",
            content = v and "레디/투표/사냥/스킬/생존/자동 수령 실행 중" or "개별 토글 상태로 복귀",
        })
    end,
})

questTab:CreateToggle({
    name = "보상 자동 수령 (일일 + 마일스톤)",
    description = "받을 수 있는 일일 보상과 마스터리·플레이타임·엔드리스 마일스톤을 자동 수령.",
    value = true,
    callback = function(v)
        S.autoClaim = v
    end,
})

questTab:CreateSection({ name = "퀘스트 현황" })

local statQuestDaily = questTab:CreateStat({ name = "일일 완료", value = 0 })
local statQuestClaim = questTab:CreateStat({ name = "받을 보상", value = 0 })
local statQuestHours = questTab:CreateStat({ name = "플레이 시간", value = 0, suffix = "h" })
local statQuestEndless = questTab:CreateStat({ name = "엔드리스 최고", value = 0 })

local questInfoText = questTab:CreateText({ name = "상태", text = "퀘스트 데이터 로딩 중..." })

local statCharTotal = questTab:CreateStat({ name = "캐릭터 미션 전체", value = 0 })
local statCharActive = questTab:CreateStat({ name = "캐릭터 활성 미션", value = 0 })
local statCharReady = questTab:CreateStat({ name = "캐릭터 준비(목록)", value = 0 })
local statCharDone = questTab:CreateStat({ name = "캐릭터 완료", value = 0 })
local charInfoText = questTab:CreateText({ name = "캐릭터 미션 상태", text = "캐릭터 미션 데이터 로딩 중..." })

questTab:CreateToggle({
    name = "캐릭터 미션 자동 대화",
    description = "미시작 미션 NPC에 말 걸기, 목표 달성 미션 NPC에 말 걸기(완료 보고).",
    value = false,
    callback = function(v)
        S.autoCharQuest = v
    end,
})

-- 검증용 노출 (실제 사용은 없음)
Hub._charStats = { statCharTotal, statCharActive, statCharReady, statCharDone }
Hub._charInfoText = charInfoText

-- 자동 퀘스트 엔진 -----------------------------------------------------------
local questState = { claimable = 0, dailyDone = 0, dailyNeed = 3, lastMsg = "없음" }

local DAILY_KO = {
    kill150 = "적 150명 처치",
    kill400 = "적 400명 처치",
    boss3 = "보스 3마리 처치",
    wave15 = "웨이브 15개 클리어",
    wave40 = "웨이브 40개 클리어",
    cash15k = "캐시 15,000 획득",
    xp500 = "마스터리 XP 500 획득",
    play30 = "30분 플레이",
    clear1 = "아무 모드 1회 클리어",
}

local function getQuestClient()
    return QuestClientMod
end

local function questInvoke(action, id)
    local qr = RS:FindFirstChild("QuestRemote")
    if not qr then return { Ok = false, Message = "QuestRemote 없음" } end
    local ok, res = pcall(function()
        if id ~= nil then return qr:InvokeServer(action, id) end
        return qr:InvokeServer(action)
    end)
    if ok and type(res) == "table" then return res end
    return { Ok = false, Message = ok and "응답 없음" or tostring(res) }
end

local function claimQuests()
    local QC = getQuestClient()
    if not (QC and QC.isReady and QC.isReady()) then return 0 end
    local claimed = 0

    local okD, daily = pcall(function() return QC.daily() end)
    if okD and daily then
        questState.dailyDone = daily.Done or 0
        questState.dailyNeed = daily.Need or 3
        if daily.AllDone and not daily.Claimed then
            local res = questInvoke("ClaimDaily")
            if res.Ok then
                claimed += 1
                questState.lastMsg = "일일 보상 수령 완료"
                task.wait(0.2)
            else
                questState.lastMsg = "일일: " .. tostring(res.Message or "실패")
            end
        end
    end

    for _, kind in ipairs({ "Mastery", "Playtime", "Endless" }) do
        local okM, list = pcall(function() return QC.milestones(kind) end)
        if okM and type(list) == "table" then
            for _, m in ipairs(list) do
                if m.Status == "Ready" and m.Id then
                    local res = questInvoke("Claim", m.Id)
                    if res.Ok then
                        claimed += 1
                        questState.lastMsg = string.format("%s 보상 수령 (%s)", kind, tostring(m.Id))
                    else
                        questState.lastMsg = string.format("%s: %s", kind, tostring(res.Message or "실패"))
                    end
                    task.wait(0.2)
                end
            end
        end
    end

    if claimed > 0 then
        local okC, c = pcall(function() return QC.claimable() end)
        if okC then questState.claimable = tonumber(c) or 0 end
    end
    return claimed
end

Hub.claimQuests = claimQuests

-- 퀘스트 UI 갱신/자동 수령은 Heartbeat 연결에서 실행.
-- (live-reload 로 task.spawn 한 스레드에서 require 후 Instance 접근 권한이 떨어지는 문제 회피)
local questBusy = false
local nextQuestPoll = 0

track(RunService.Heartbeat:Connect(function()
    if Hub.stopped or questBusy then return end
    local now = os.clock()
    if now < nextQuestPoll then return end
    nextQuestPoll = now + 0.5
    questBusy = true
    local qok, qerr = pcall(function()
        local QC = getQuestClient()
        if QC and QC.isReady and QC.isReady() then
            local okD, daily = pcall(function() return QC.daily() end)
            if okD and daily then
                questState.dailyDone = daily.Done or 0
                questState.dailyNeed = daily.Need or 3
                statSet(statQuestDaily, questState.dailyDone)
            end
            local okC, c = pcall(function() return QC.claimable() end)
            if okC then
                questState.claimable = tonumber(c) or 0
                statSet(statQuestClaim, questState.claimable)
            end
            local okH, secs = pcall(function() return QC.playSeconds() end)
            if okH then statSet(statQuestHours, math.floor((tonumber(secs) or 0) / 3600)) end
            local okE, eb = pcall(function() return QC.endlessBest() end)
            if okE then statSet(statQuestEndless, tonumber(eb) or 0) end

            local lines = {}
            if okD and daily then
                local stateText = daily.Claimed and "수령 완료" or (daily.AllDone and "수령 가능" or "진행 중")
                table.insert(lines, string.format("일일 %d/%d · %s", questState.dailyDone, questState.dailyNeed, stateText))
                for _, q in ipairs(daily.Quests or {}) do
                    local def = q.Def or {}
                    local title = DAILY_KO[def.Id] or def.Title or def.Id or "?"
                    table.insert(lines, string.format("- %s %d/%d%s", title, math.floor(q.Progress or 0), def.Target or 0, q.Done and " ✓" or ""))
                end
            end
            table.insert(lines, "받을 보상: " .. tostring(questState.claimable) .. " · 최근: " .. tostring(questState.lastMsg))
            textSet(questInfoText, table.concat(lines, "\n"))

            if claimOn() and tick() - (Hub.lastClaimTry or 0) > 4 then
                Hub.lastClaimTry = tick()
                local n = claimQuests()
                if n > 0 then
                    local okC2, c2 = pcall(function() return QC.claimable() end)
                    if okC2 then
                        questState.claimable = tonumber(c2) or 0
                        statSet(statQuestClaim, questState.claimable)
                    end
                end
            end
        else
            textSet(questInfoText, "퀘스트 데이터 로딩 중...")
        end
    end)
    if not qok then
        Hub.lastQuestErr = tostring(qerr)
    end
    questBusy = false
end))

-- 캐릭터 미션 엔진 ----------------------------------------------------------
local function getMissionCatalog()
    return MissionCatalogMod
end

local function getMissionList()
    local mod = getMissionCatalog()
    if not mod or not mod.List then return {} end
    return mod.List
end

local function charMissionInfo(m)
    local mod = getMissionCatalog()
    if not mod then return nil end
    local okA, isA = pcall(function() return mod.isActive(LP, m) end)
    if not okA then return { active = false, complete = false, done = 0, total = 0, err = tostring(isA) } end
    local info = { active = isA == true, complete = false, done = 0, total = 0 }
    if info.active then
        local okC, isC = pcall(function() return mod.isComplete(LP, m) end)
        if okC then
            info.complete = isC == true
            if not info.complete then
                local okP, d, t = pcall(function() return mod.missionProgress(LP, m) end)
                if okP then
                    info.done = tonumber(d) or 0
                    info.total = tonumber(t) or 0
                else
                    info.err = tostring(d)
                end
            end
        else
            info.err = tostring(isC)
        end
    end
    return info
end

local function refreshCharMissions()
    local mod = getMissionCatalog()
    if not mod then
        textSet(charInfoText, "캐릭터 미션 데이터 로딩 중...")
        return
    end
    local nTotal, nActive, nReady, nDone = 0, 0, 0, 0
    local lines = { "캐릭터 미션 " .. tostring(#(mod.List or {})) .. "개" }
    for _, m in ipairs(mod.List or {}) do
        nTotal += 1
        local info = charMissionInfo(m)
        if not info then
            table.insert(lines, string.format("%s : ? (데이터 오류)", tostring(m.Id)))
        elseif info.err and not info.active and not info.complete then
            table.insert(lines, string.format("%s %s : ? (%s)", tostring(m.Id), tostring(m.Title), tostring(info.err)))
        elseif info.complete then
            nDone += 1
            table.insert(lines, string.format("%s %s : 완료", tostring(m.Id), tostring(m.Title)))
        elseif not info.active then
            table.insert(lines, string.format("%s %s : 미시작 (TALK TO %s)", tostring(m.Id), tostring(m.Title), tostring(m.Npc)))
        else
            nActive += 1
            local ready = (info.total <= 0) or (info.done >= info.total)
            if info.err then
                table.insert(lines, string.format("%s %s : ?/%s (Npc %s)", tostring(m.Id), tostring(m.Title), tostring(info.total), tostring(m.Npc)))
            elseif ready then
                nReady += 1
                table.insert(lines, string.format("%s %s : 준비 - RETURN TO %s", tostring(m.Id), tostring(m.Title), tostring(m.Npc)))
            else
                table.insert(lines, string.format("%s %s : %d/%d (Npc %s)", tostring(m.Id), tostring(m.Title), info.done, info.total, tostring(m.Npc)))
            end
        end
    end
    statSet(statCharTotal, nTotal)
    statSet(statCharActive, nActive)
    statSet(statCharReady, nReady)
    statSet(statCharDone, nDone)
    textSet(charInfoText, table.concat(lines, "\n"))
end

-- NPC 찾기 / 말 걸기 -----------------------------------------------------
local NPC_ALIASES = {
    ["chief engi"] = { "chief engineer camera", "chief engi" },
    ["engineer cctv man"] = { "engineer camera man", "engineer cctv man" },
    ["engineer speaker man"] = { "engineer speaker man", "siren quest giver" },
    ["scientist tv screen"] = { "scientist tv man[quest]", "scientist tv screen" },
    ["scientist cctv man"] = { "scientist camera man", "scientist cctv man" },
    ["energized"] = { "energized tv", "energized" },
    ["dark amplifier"] = { "dark speakerman", "dark amplifier" },
    ["agent mutant"] = { "agent mutant" },
    ["mysterious camera man"] = { "mysterious camera man" },
}

local function findNpcModel(npcName)
    if not npcName then return nil end
    local needle = string.lower(tostring(npcName))
    local aliases = NPC_ALIASES[needle] or { needle }

    local function scoreName(nameLower)
        if nameLower == needle then return 100 end
        local bestA = 0
        for _, a in ipairs(aliases) do
            if nameLower == a then bestA = math.max(bestA, 90)
            elseif nameLower:find(a, 1, true) or a:find(nameLower, 1, true) then bestA = math.max(bestA, 70)
            end
        end
        if bestA > 0 then return bestA end
        -- 토큰 매칭: needle의 주요 단어가 모델명에 포함되는지
        local hits, total = 0, 0
        for token in string.gmatch(needle, "%S+") do
            if #token >= 3 then
                total += 1
                if nameLower:find(token, 1, true) then hits += 1 end
            end
        end
        if total >= 2 and hits >= math.max(2, total - 1) then
            return 40 + hits
        end
        return 0
    end

    local best, bestScore = nil, -1
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("Model") then
            local nl = string.lower(d.Name)
            local s = scoreName(nl)
            if s > 0 then
                -- 프롬프트 있는 모델 우선
                local hasPrompt = false
                for _, c in ipairs(d:GetDescendants()) do
                    if c:IsA("ProximityPrompt") then hasPrompt = true break end
                end
                local score = s + (hasPrompt and 20 or 0)
                if score > bestScore then
                    best, bestScore = d, score
                    if score >= 120 then break end
                end
            end
        end
    end
    return best
end

local function findNpcPrompt(model)
    if not model then return nil end
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("ProximityPrompt") and d.Enabled then return d end
    end
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("ProximityPrompt") then return d end
    end
    return nil
end

local function getPromptWorldPos(prompt)
    if not prompt then return nil end
    local p = prompt.Parent
    local ok, pos = pcall(function()
        if p and p:IsA("Attachment") then return p.WorldPosition end
        if p and p:IsA("BasePart") then return p.Position end
        if p and p.Parent then
            local m = p.Parent
            if m:IsA("Model") then return m:GetPivot().Position end
            if m:IsA("BasePart") then return m.Position end
        end
        if prompt.Parent and prompt.Parent.Parent and prompt.Parent.Parent:IsA("Model") then
            return prompt.Parent.Parent:GetPivot().Position
        end
        return nil
    end)
    if ok and pos then return pos end
    return nil
end

local function talkToPrompt(prompt, model)
    task.spawn(function()
        local ok, err = pcall(function()
            local hrp = getHRP()
            if not hrp then return end
            local npcPos = getPromptWorldPos(prompt)
            if not npcPos and model then
                local okp, p = pcall(function() return model:GetPivot().Position end)
                if okp then npcPos = p end
            end
            if npcPos then
                hrp.CFrame = CFrame.new(npcPos + Vector3.new(0, 2, -5))
                task.wait(0.35)
            end

            if typeof(fireproximityprompt) == "function" then
                local okf = pcall(function() fireproximityprompt(prompt) end)
                if okf then
                    task.wait(0.2)
                    return
                end
            end

            prompt:InputHoldBegin()
            task.wait(0.35)
            prompt:InputHoldEnd()
        end)
        if not ok then
            warn("[BBS Hub] 대화 트리거 실패: " .. tostring(err))
        end
    end)
end

local lastTalk = {}

local function autoTalkToMissions()
    local mod = getMissionCatalog()
    if not mod then return end
    for _, m in ipairs(mod.List or {}) do
        local info = charMissionInfo(m)
        if info and not info.complete then
            local ready = info.active and ((info.total <= 0) or (info.done >= info.total))
            local wantTalk = (not info.active) or ready
            if wantTalk then
                local last = lastTalk[m.Id]
                if last == nil or tick() - last > 6 then
                    lastTalk[m.Id] = tick()
                    local model = findNpcModel(m.Npc)
                    if model then
                        local prompt = findNpcPrompt(model)
                        if prompt then
                            talkToPrompt(prompt, model)
                        end
                    end
                end
            end
        end
    end
end

-- 캐릭터 미션 폴링 (Heartbeat, 0.5s) -------------------------------------
local nextCharPoll = 0

track(RunService.Heartbeat:Connect(function()
    if Hub.stopped then return end
    local now = os.clock()
    if now < nextCharPoll then return end
    nextCharPoll = now + 0.5
    local ok, err = pcall(function()
        refreshCharMissions()
        if S.autoQuest == true or S.autoCharQuest == true then
            autoTalkToMissions()
        end
    end)
    if not ok then
        Hub.lastCharErr = tostring(err)
    end
end))

-- 텔레포트 ------------------------------------------------------------------
local tpTab = window:CreateTab({ name = "텔레포트", icon = 100604009889706 })
tpTab:CreateSection({ name = "지역" })

local function findPos(name)
    local obj = workspace:FindFirstChild(name, true)
    if not obj then return nil end
    local ok, pos = pcall(function() return obj:GetPivot().Position end)
    if ok then return pos end
    local ok2, pos2 = pcall(function() return obj.Position end)
    if ok2 then return pos2 end
    return nil
end

local function addTpButton(label, name)
    tpTab:CreateButton({
        name = label,
        callback = function()
            local pos = findPos(name)
            local hrp = getHRP()
            if not pos or not hrp then
                window:Toast({ title = "텔레포트 실패", content = name .. " 위치를 못 찾음" })
                return
            end
            hrp.CFrame = CFrame.new(pos + Vector3.new(0, 4, 0))
        end,
    })
end

addTpButton("스피커맨 기지", "Speakerman Base")
addTpButton("TV맨 기지", "TV Man Base")
addTpButton("로비 스피커", "Lobby Speaker")
addTpButton("로비 TV", "Lobby TV")
addTpButton("헬리콥터 상점", "HelicopterShop")
addTpButton("할로윈 상점", "Halloween Shop")
addTpButton("MrSeller", "MrSeller")
addTpButton("사이렌 퀘스트", "Siren Quest Giver")
addTpButton("과학자 TV맨 퀘스트", "Scientist TV Man[Quest]")
addTpButton("에스파다 아레나", "EspadaArena")

-- 정보 ----------------------------------------------------------------------
local infoTab = window:CreateTab({ name = "정보", icon = 85925158736685 })
infoTab:CreateSection({ name = "실시간" })

local statMoney = infoTab:CreateStat({ name = "돈", value = 0 })
local statAct = infoTab:CreateStat({ name = "Act", value = 0 })
local statToilet = infoTab:CreateStat({ name = "남은 화장실", value = 0 })
local statTimer = infoTab:CreateStat({ name = "타이머", value = 0 })
local statFps = infoTab:CreateStat({ name = "FPS", value = 0 })
local statPing = infoTab:CreateStat({ name = "핑", value = 0, suffix = "ms" })

infoTab:CreateSection({ name = "서버" })

local jobText = infoTab:CreateText({
    name = "Job ID",
    text = game.JobId ~= "" and game.JobId or "(Studio / 비공개)",
})

infoTab:CreateButton({
    name = "Job ID 복사",
    callback = function()
        local text = string.format("%s | place %d", game.JobId, game.PlaceId)
        if setclipboard then
            setclipboard(text)
            window:Toast({ title = "복사 완료", content = text })
        end
    end,
})

infoTab:CreateButton({
    name = "서버 리조인",
    callback = function()
        pcall(function()
            TeleportService:Teleport(game.PlaceId, LP)
        end)
    end,
})

-- 하단 키 -------------------------------------------------------------------
local function toggleWindow()
    local ok = pcall(function() window:ToggleHide() end)
    if not ok then
        pcall(function() window:SetVisible(not window.Visible) end)
    end
end

track(UIS.InputBegan:Connect(function(input, processed)
    if processed then return end
    if input.KeyCode == Enum.KeyCode.RightShift then
        toggleWindow()
    end
end))

-- 루프 ----------------------------------------------------------------------
-- 대상 갱신
task.spawn(function()
    while not Hub.stopped do
        Hub.targets = collectTargets()
        task.wait(0.35)
    end
end)

-- ESP 갱신
local function clearEsp(model)
    local obj = Hub.esp[model]
    if obj then
        pcall(function() if obj.hl then obj.hl:Destroy() end end)
        pcall(function() if obj.bb then obj.bb:Destroy() end end)
        Hub.esp[model] = nil
    end
end

task.spawn(function()
    while not Hub.stopped do
        if S.espEnemy then
            local alive = {}
            local maxDist = S.espDist or 600
            local hrp = getHRP()
            local origin = hrp and hrp.Position or Camera.CFrame.Position
            for _, t in ipairs(Hub.targets) do
                local model = t.model
                if model.Parent then
                    alive[model] = true
                    local obj = Hub.esp[model]
                    if not obj then
                        local hl = Instance.new("Highlight")
                        hl.Name = "BBS_ESP"
                        hl.FillColor = S.espColor or Color3.fromRGB(255, 70, 70)
                        hl.OutlineColor = Color3.fromRGB(255, 255, 255)
                        hl.FillTransparency = 0.55
                        hl.OutlineTransparency = 0
                        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                        hl.Adornee = model
                        hl.Parent = model

                        local bb = Instance.new("BillboardGui")
                        bb.Name = "BBS_ESP_BB"
                        bb.Size = UDim2.fromOffset(190, 46)
                        bb.StudsOffset = Vector3.new(0, 2.6, 0)
                        bb.AlwaysOnTop = true
                        bb.MaxDistance = maxDist
                        local head = model:FindFirstChild("Head") or t.root
                        bb.Adornee = head
                        bb.Parent = head

                        local label = Instance.new("TextLabel")
                        label.BackgroundTransparency = 1
                        label.Size = UDim2.fromScale(1, 0.55)
                        label.Font = Enum.Font.GothamBold
                        label.TextScaled = true
                        label.TextColor3 = Color3.new(1, 1, 1)
                        label.TextStrokeTransparency = 0.35
                        label.Text = model.Name
                        label.Parent = bb

                        local sub = Instance.new("TextLabel")
                        sub.BackgroundTransparency = 1
                        sub.Position = UDim2.fromScale(0, 0.55)
                        sub.Size = UDim2.fromScale(1, 0.45)
                        sub.Font = Enum.Font.Gotham
                        sub.TextScaled = true
                        sub.TextColor3 = Color3.fromRGB(255, 220, 120)
                        sub.TextStrokeTransparency = 0.4
                        sub.Text = ""
                        sub.Parent = bb

                        obj = { hl = hl, bb = bb, label = label, sub = sub }
                        Hub.esp[model] = obj
                    end
                    local dist = (t.root.Position - origin).Magnitude
                    local visible = dist <= maxDist
                    obj.hl.Enabled = visible
                    obj.bb.Enabled = visible
                    obj.hl.FillColor = S.espColor or Color3.fromRGB(255, 70, 70)
                    obj.bb.MaxDistance = maxDist
                    if S.espInfo then
                        obj.sub.Text = string.format("%d HP  ·  %dm", math.max(0, math.floor(t.hum.Health)), math.floor(dist))
                    else
                        obj.sub.Text = ""
                    end
                end
            end
            for model in pairs(Hub.esp) do
                if not alive[model] then clearEsp(model) end
            end
        end
        task.wait(0.2)
    end
end)

-- 에임 / 자동사격
local lastShoot = 0

local function getAimTarget()
    local hrp = getHRP()
    if not hrp then return nil end
    local camPos = Camera.CFrame.Position
    local look = Camera.CFrame.LookVector
    local fov = S.aimFov or 90
    local best, bestDist = nil, math.huge
    for _, t in ipairs(Hub.targets) do
        local part = (S.aimHead and t.model:FindFirstChild("Head")) or t.root
        local pos = part.Position
        local dir = (pos - camPos)
        local dist = dir.Magnitude
        if dist > 1 and dist < (S.espDist or 600) then
            local ang = math.deg(math.acos(math.clamp(dir.Unit:Dot(look), -1, 1)))
            if ang <= fov / 2 and dist < bestDist then
                best, bestDist = pos, dist
            end
        end
    end
    return best
end

local function hitTarget()
    local use = S.autoShoot == true
    if not use then return end
    local target = getAimTarget()
    if target then
        if S.autoShootFacing ~= false then
            local hrp = getHRP()
            if hrp then
                hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(target.X, hrp.Position.Y, target.Z))
            end
        end
        if tick() - lastShoot > 0.12 then
            lastShoot = tick()
            doM1()
        end
    end
end

track(RunService.RenderStepped:Connect(function()
    if Hub.stopped then return end
    if not (S.aim or S.autoShoot) then return end
    local target = getAimTarget()
    if not target then return end

    if S.aim then
        local camPos = Camera.CFrame.Position
        local goal = CFrame.lookAt(camPos, target)
        local smooth = 1 - math.clamp((S.aimSmooth or 35) / 100, 0, 0.98)
        Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(smooth * 0.25, 0.02, 1))
    end

    if S.autoShoot then
        hitTarget()
    end
end))

-- FOV 원
if Drawing then
    local circle = Drawing.new("Circle")
    circle.Visible = false
    circle.Thickness = 1.5
    circle.Filled = false
    circle.Color = Color3.fromRGB(120, 220, 255)
    circle.Transparency = 0.6
    Hub.drawings.circle = circle

    track(RunService.RenderStepped:Connect(function()
        if Hub.stopped then return end
        if S.fovCircle then
            local fov = S.aimFov or 90
            local vp = Camera.ViewportSize
            circle.Visible = true
            circle.Position = vp / 2
            circle.Radius = math.tan(math.rad(fov / 2)) / math.tan(math.rad(Camera.FieldOfView / 2)) * (vp.Y / 2)
        else
            circle.Visible = false
        end
    end))
end

-- 플라이
local flyBV, flyBG

local function stopFly()
    if flyBV then flyBV:Destroy() flyBV = nil end
    if flyBG then flyBG:Destroy() flyBG = nil end
    local hum = getHumanoid()
    if hum then hum.PlatformStand = false end
end

task.spawn(function()
    while not Hub.stopped do
        if S.fly then
            local hrp = getHRP()
            local hum = getHumanoid()
            if hrp and hum then
                if not flyBV then
                    flyBV = Instance.new("BodyVelocity")
                    flyBV.Name = "BBS_FLY"
                    flyBV.MaxForce = Vector3.new(1e5, 1e5, 1e5)
                    flyBV.Velocity = Vector3.zero
                    flyBV.Parent = hrp
                    flyBG = Instance.new("BodyGyro")
                    flyBG.Name = "BBS_FLY"
                    flyBG.MaxTorque = Vector3.new(1e5, 1e5, 1e5)
                    flyBG.P = 1000
                    flyBG.Parent = hrp
                    hum.PlatformStand = true
                end
                local move = Vector3.zero
                if UIS:IsKeyDown(Enum.KeyCode.W) then move += Camera.CFrame.LookVector end
                if UIS:IsKeyDown(Enum.KeyCode.S) then move -= Camera.CFrame.LookVector end
                if UIS:IsKeyDown(Enum.KeyCode.A) then move -= Camera.CFrame.RightVector end
                if UIS:IsKeyDown(Enum.KeyCode.D) then move += Camera.CFrame.RightVector end
                if UIS:IsKeyDown(Enum.KeyCode.Space) then move += Vector3.new(0, 1, 0) end
                if UIS:IsKeyDown(Enum.KeyCode.LeftControl) then move -= Vector3.new(0, 1, 0) end
                if move.Magnitude > 0 then move = move.Unit end
                flyBV.Velocity = move * (S.flySpeed or 80)
                flyBG.CFrame = Camera.CFrame
            end
        elseif flyBV then
            stopFly()
        end
        task.wait(0.03)
    end
end)

-- 노클립
task.spawn(function()
    while not Hub.stopped do
        if S.noclip then
            local ch = getChar()
            if ch then
                for _, p in ipairs(ch:GetDescendants()) do
                    if p:IsA("BasePart") then p.CanCollide = false end
                end
            end
        end
        task.wait(0.2)
    end
end)

-- 생존: 갓 모드(즉시 HP 0 → 부활 유도) / 보이드 방지 / 플링 방지 ---------
local safePos = nil

track(RunService.Heartbeat:Connect(function()
    if Hub.stopped then return end
    local ch = getChar()
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not (hum and hrp) then return end

    if feature("godMode") and hum.MaxHealth > 0 and hum.Health > 0 then
        local pct = hum.Health / hum.MaxHealth * 100
        if pct <= (S.godHp or 99) then
            hum.Health = 0
        end
    end

    if hrp.Position.Y > -100 and hum.FloorMaterial ~= Enum.Material.Air then
        safePos = hrp.Position
    end

    if feature("antiVoid") and safePos and hrp.Position.Y < (S.voidY or -300) then
        hrp.CFrame = CFrame.new(safePos + Vector3.new(0, 5, 0))
    end

    if feature("antiFling") and hrp.AssemblyLinearVelocity.Magnitude > 900 then
        hrp.AssemblyLinearVelocity = Vector3.zero
    end
end))

-- 자동 아이템 줍기
task.spawn(function()
    while not Hub.stopped do
        if feature("autoPickup") then
            local hrp = getHRP()
            local items = workspace:FindFirstChild("DroppedItems")
            if hrp and items then
                local origin = hrp.Position
                for _, d in ipairs(items:GetDescendants()) do
                    if d:IsA("BasePart") and (d.Position - origin).Magnitude < 150 then
                        pcall(function()
                            firetouchinterest(d, hrp, true)
                            firetouchinterest(d, hrp, false)
                        end)
                    end
                end
            end
        end
        task.wait(0.4)
    end
end)

-- 무한 점프
track(UIS.JumpRequest:Connect(function()
    if S.infJump then
        local hum = getHumanoid()
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end
end))

-- 안티 AFK
track(LP.Idled:Connect(function()
    if not (S.antiAfk ~= false or S.autoQuest == true) then return end
    pcall(function()
        if VirtualUser then
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end
    end)
end))

-- 자동 레디 / 스킵 / 투표
local lastVote = 0
local readyPhaseActive = false
local readyPhaseAt = 0
local readySent = false
local menuWasOpen = false
local READY_DELAY = 25

task.spawn(function()
    while not Hub.stopped do
        local now = tick()
        local pg = LP.PlayerGui

        -- 준비 페이즈(로비: Play 미션 투표 GUI가 열리고 WavesGui가 꺼진 상태)
        local playGui = pg:FindFirstChild("Play")
        local wavesGui = pg:FindFirstChild("WavesGui")
        local inReadyPhase = playGui ~= nil and playGui.Enabled and (wavesGui == nil or not wavesGui.Enabled)
        if inReadyPhase and not readyPhaseActive then
            readyPhaseActive = true
            readyPhaseAt = now
            readySent = false
        elseif not inReadyPhase and readyPhaseActive then
            readyPhaseActive = false
        end

        local holdoutOn = S.holdoutFarm == true
        local wantReady = feature("autoReady") or holdoutOn
        if wantReady and readyPhaseActive and not readySent and now - readyPhaseAt >= READY_DELAY then
            readySent = true
            local readyRemote = RS:FindFirstChild("GetReadyRemote")
            if readyRemote then
                pcall(function() readyRemote:FireServer("1", true) end)
            end
        end

        local chrGui = pg:FindFirstChild("ChrGUI")
        local menuOpen = chrGui ~= nil and chrGui.Enabled == true
        if wantReady and menuOpen and not menuWasOpen then
            local readyRemote = RS:FindFirstChild("GetReadyRemote")
            if readyRemote then
                pcall(function() readyRemote:FireServer("2", true) end)
            end
        end
        menuWasOpen = menuOpen

        if S.autoSkip then
            local skipRemote = RS:FindFirstChild("SetSettingAutoSkipWave")
            if skipRemote then pcall(function() skipRemote:FireServer(true) end) end
        end

        if feature("autoVote") or holdoutOn then
            -- 홀드아웃 파밍 중에는 저장된 S.voteMode 를 건드리지 않고 이번 투표만 AstroV2 로 고정.
            local mode = S.voteMode or "Normal"
            if holdoutOn then mode = "AstroV2" end
            local voteRemote = RS:FindFirstChild("Vote")
            if voteRemote and now - lastVote > 1.5 and isVoteCardVisible(mode) then
                lastVote = now
                pcall(function() voteRemote:FireServer(mode) end)
            end
        end

        task.wait(1)
    end
end)

-- GUI 위에서 자동 클릭 방지 --------------------------------------------------
local hubGuiCache = nil
local hubHitCache = {}
local hubHitCacheAt = 0

local function findHubScreenGui()
    local function fromRoot(root)
        if not root then return nil end
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text == "BBS Hub" then
                local g = d
                while g and not g:IsA("ScreenGui") do g = g.Parent end
                return g
            end
        end
        return nil
    end
    local ok, hui = pcall(gethui)
    local g = ok and fromRoot(hui) or nil
    if not g then g = fromRoot(game:GetService("CoreGui")) end
    return g
end

mouseOverGui = function()
    local m = UIS:GetMouseLocation()
    local x, y = m.X, m.Y

    local ok, objs = pcall(function()
        return LP.PlayerGui:GetGuiObjectsAtPosition(x, y)
    end)
    if ok and objs then
        for _, o in ipairs(objs) do
            if o:IsA("GuiButton") or o:IsA("TextBox") or o:IsA("ScrollingFrame") or o.Active then
                return true
            end
        end
    end

    if not hubGuiCache or not hubGuiCache.Parent then
        hubGuiCache = findHubScreenGui()
        hubHitCacheAt = 0
    end
    if hubGuiCache and hubGuiCache.Enabled then
        if tick() - hubHitCacheAt > 1 then
            hubHitCacheAt = tick()
            hubHitCache = {}
            for _, d in ipairs(hubGuiCache:GetDescendants()) do
                if d:IsA("GuiObject") and (d:IsA("GuiButton") or d:IsA("TextBox") or d:IsA("ScrollingFrame") or d.Active) then
                    table.insert(hubHitCache, d)
                end
            end
        end
        for _, d in ipairs(hubHitCache) do
            if d.Parent and d.Visible then
                local ap = d.AbsolutePosition
                local asz = d.AbsoluteSize
                if x >= ap.X and x <= ap.X + asz.X and y >= ap.Y and y <= ap.Y + asz.Y then
                    return true
                end
            end
        end
    end

    return false
end

Hub.mouseOverGui = mouseOverGui

-- 자동 사냥 / 자동 스킬 루프 -------------------------------------------------
local SKILL_KEYS = { "Q", "E", "R", "T", "Y", "F", "G", "H", "Z", "X", "C", "V", "B" }
local farmState = { target = nil, tween = nil, lastClick = 0, hasTarget = false }

-- 홀드아웃 자동 파밍 상태 (자동사냥 루프가 이 상태를 보고 양보)
local holdoutState = {
    phase = "idle",      -- idle / loop / center / result
    moving = false,
    waypoint = 1,
    rounds = 0,
    tokens = 0,
    lastToken = nil,
    protect = false,
    platform = nil,
    hum = nil,
    humConn = nil,
    resultText = "",
}

local function sendKey(name)
    local kc = Enum.KeyCode[name]
    if not kc then return end
    pcall(function() VIM:SendKeyEvent(true, kc, false, game) end)
    task.wait(0.05)
    pcall(function() VIM:SendKeyEvent(false, kc, false, game) end)
end

task.spawn(function()
    while not Hub.stopped do
        local hrp = getHRP()
        if feature("autoFarm") and hrp and not holdoutState.moving then
            local origin = hrp.Position
            local best, bestDist = nil, math.huge
            for _, t in ipairs(Hub.targets) do
                if t.model.Parent and t.hum.Health > 0 then
                    local d = (t.root.Position - origin).Magnitude
                    if d < bestDist then
                        best, bestDist = t, d
                    end
                end
            end
            farmState.hasTarget = best ~= nil
            if best then
                farmState.goalPos = best.root.Position
                if (S.farmMode or "tween") == "teleport" then
                    local tpos = best.root.Position
                    local dir = origin - tpos
                    dir = Vector3.new(dir.X, 0, dir.Z)
                    if dir.Magnitude < 0.05 then dir = Vector3.new(1, 0, 0) end
                    local dest = tpos + dir.Unit * 4.5
                    dest = Vector3.new(dest.X, hrp.Position.Y, dest.Z)
                    local drift = (Vector3.new(origin.X, 0, origin.Z) - Vector3.new(dest.X, 0, dest.Z)).Magnitude
                    if farmState.tpTarget ~= best.model or drift > 6 then
                        if not S.fly then
                            hrp.CFrame = CFrame.lookAt(dest, Vector3.new(tpos.X, dest.Y, tpos.Z))
                        end
                        farmState.tpTarget = best.model
                    end
                else
                    farmState.tpTarget = nil
                end
                farmState.target = best.model
                if bestDist <= 14 then
                    local tpos = best.root.Position
                    if not S.fly then
                        hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(tpos.X, hrp.Position.Y, tpos.Z))
                    end
                    if tick() - farmState.lastClick > 0.1 then
                        farmState.lastClick = tick()
                        doM1()
                    end
                end
            else
                farmState.target = nil
                farmState.goalPos = nil
                farmState.tpTarget = nil
            end
        else
            farmState.hasTarget = false
            farmState.goalPos = nil
            farmState.tpTarget = nil
        end
        task.wait(0.1)
    end
end)

-- 부드러운 이동 (Tween 모드: 매 프레임 보간)
track(RunService.RenderStepped:Connect(function(dt)
    if Hub.stopped then return end
    if not feature("autoFarm") or S.fly then return end
    if (S.farmMode or "tween") ~= "tween" then return end
    local goal = farmState.goalPos
    local hrp = getHRP()
    if not (goal and hrp) then return end
    local pos = hrp.Position
    local flat = Vector3.new(goal.X - pos.X, 0, goal.Z - pos.Z)
    local dist = flat.Magnitude
    local stopDist = 4.5
    if dist <= stopDist then
        if not S.fly then
            hrp.CFrame = CFrame.lookAt(pos, Vector3.new(goal.X, pos.Y, goal.Z))
        end
        return
    end
    local speed = math.max(20, S.farmSpeed or 100)
    local step = math.min(speed * dt, dist - stopDist)
    local newPos = pos + flat.Unit * step
    hrp.CFrame = CFrame.lookAt(newPos, Vector3.new(goal.X, newPos.Y, goal.Z))
    hrp.AssemblyLinearVelocity = Vector3.zero
end))

task.spawn(function()
    while not Hub.stopped do
        local use = feature("autoSkills")
        if use and S.syncSkills then
            use = feature("autoFarm") and farmState.hasTarget == true
        end
        if use then
            local key = S.skillKey or "ALL"
            if key == "ALL" then
                for _, k in ipairs(SKILL_KEYS) do
                    if Hub.stopped or not feature("autoSkills") then break end
                    if S.syncSkills and not (feature("autoFarm") and farmState.hasTarget) then break end
                    sendKey(k)
                    task.wait(0.08)
                end
                task.wait(0.2)
            else
                sendKey(key)
                task.wait(0.12)
            end
        else
            task.wait(0.1)
        end
    end
end)

-- 홀드아웃 자동 파밍 (Invasion Holdout / AstroV2) ---------------------------
local HOLDOUT_MODE = "AstroV2"
local HOLDOUT_POINTS = {
    Vector3.new(-667.04, 294.55, -541.59),
    Vector3.new(490.13, 297.22, -541.59),
    Vector3.new(447.9, 297.11, 487.81),
    Vector3.new(-666.23, 297.03, 487.7),
}
local HOLDOUT_CENTER = Vector3.new(-30.87, 2.07, -14.92)
local HOLDOUT_FINAL_TRIGGER = 12
local HOLDOUT_FLY_SPEED = 400

local function getAstroTokens()
    local ok, v = pcall(function()
        local data = LP:FindFirstChild("_Data")
        local items = data and data:FindFirstChild("Items")
        local tok = items and items:FindFirstChild("Astro Token")
        return tok and tonumber(tok.Value)
    end)
    return ok and v or nil
end

holdoutState.lastToken = getAstroTokens()

local function holdoutDestroyPlatform()
    if holdoutState.platform then
        pcall(function() holdoutState.platform:Destroy() end)
        holdoutState.platform = nil
    end
end

local function holdoutGetPlatform()
    local p = holdoutState.platform
    if p and p.Parent then return p end
    p = Instance.new("Part")
    p.Name = "BBS_HoldoutPlatform"
    p.Size = Vector3.new(8, 1, 8)
    p.Transparency = 1
    p.Anchored = true
    p.CanCollide = true
    p.CanQuery = false
    p.CanTouch = false
    p.CastShadow = false
    p.Parent = workspace
    holdoutState.platform = p
    return p
end

local function holdoutAttachHumanoid(hum)
    if holdoutState.hum == hum then return end
    if holdoutState.humConn then
        pcall(function() holdoutState.humConn:Disconnect() end)
    end
    holdoutState.hum = hum
    holdoutState.humConn = hum.HealthChanged:Connect(function(h)
        if not holdoutState.protect or S.holdoutFarm ~= true then return end
        if hum.Parent and h > 0 and hum.Health > 0 then
            local maxHp = hum.MaxHealth
            if maxHp > 0 and hum.Health < maxHp then
                hum.Health = maxHp
            end
        end
    end)
end

track(RunService.RenderStepped:Connect(function(dt)
    if Hub.stopped then return end
    if S.holdoutFarm ~= true then
        if holdoutState.moving or holdoutState.platform or holdoutState.phase ~= "idle" or holdoutState.protect then
            holdoutState.phase = "idle"
            holdoutState.moving = false
            holdoutState.protect = false
            holdoutDestroyPlatform()
        end
        return
    end

    local modeInst = workspace:FindFirstChild("Mode")
    local waveInst = workspace:FindFirstChild("Wave")
    local timerInst = workspace:FindFirstChild("TimerWave")
    local modeVal = modeInst and modeInst.Value or nil
    local waveVal = waveInst and tonumber(waveInst.Value) or 0
    local timerVal = timerInst and tonumber(timerInst.Value) or 0
    local inRound = modeVal == HOLDOUT_MODE and waveVal >= 1

    if not inRound then
        if holdoutState.phase ~= "idle" or holdoutState.moving or holdoutState.platform then
            holdoutState.phase = "idle"
            holdoutState.moving = false
            holdoutState.protect = false
            holdoutDestroyPlatform()
        end
        return
    end

    local mrGui = LP.PlayerGui:FindFirstChild("ModeResult")
    if mrGui and mrGui.Enabled then
        holdoutState.phase = "result"
        holdoutState.moving = false
        holdoutState.protect = false
        holdoutDestroyPlatform()
        return
    end
    if holdoutState.phase == "result" then
        if timerVal > 60 then
            holdoutState.phase = "loop"
            holdoutState.waypoint = 1
        else
            holdoutState.moving = false
            holdoutState.protect = false
            holdoutDestroyPlatform()
            return
        end
    end

    if holdoutState.phase == "idle" then
        holdoutState.phase = "loop"
        holdoutState.waypoint = 1
    end
    if timerVal <= HOLDOUT_FINAL_TRIGGER then
        holdoutState.phase = "center"
    elseif holdoutState.phase == "center" and timerVal > HOLDOUT_FINAL_TRIGGER + 5 then
        holdoutState.phase = "loop"
        holdoutState.waypoint = 1
    end

    local ch = getChar()
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not (ch and hum and hrp) or hum.Health <= 0 then
        holdoutState.moving = false
        holdoutState.protect = true
        return
    end

    holdoutAttachHumanoid(hum)
    holdoutState.protect = true
    if hum.Health < hum.MaxHealth then
        hum.Health = hum.MaxHealth
    end

    local plat = holdoutGetPlatform()
    local cur = hrp.Position
    local target
    local lock = false
    if holdoutState.phase == "center" then
        target = HOLDOUT_CENTER
        if (cur - target).Magnitude <= 2 then lock = true end
    else
        local wp = HOLDOUT_POINTS[holdoutState.waypoint] or HOLDOUT_POINTS[1]
        if (cur - wp).Magnitude <= 8 then
            holdoutState.waypoint = (holdoutState.waypoint % #HOLDOUT_POINTS) + 1
            wp = HOLDOUT_POINTS[holdoutState.waypoint]
        end
        target = wp
    end

    local nextPos
    if lock then
        nextPos = target
    else
        local delta = target - cur
        local dist = delta.Magnitude
        local step = math.min(math.max(0, HOLDOUT_FLY_SPEED * dt), dist)
        nextPos = cur + (dist > 0.001 and delta.Unit * step or Vector3.zero)
    end
    plat.CFrame = CFrame.new(nextPos - Vector3.new(0, 3.5, 0))
    hrp.CFrame = CFrame.new(nextPos)
    hrp.AssemblyLinearVelocity = Vector3.zero
    holdoutState.moving = true
end))

local modeResultRemote = RS:FindFirstChild("ModeResult")
if modeResultRemote then
    track(modeResultRemote.OnClientEvent:Connect(function(payload)
        if type(payload) ~= "table" then return end
        if payload.Kind ~= "Show" or payload.Mode ~= HOLDOUT_MODE or S.holdoutFarm ~= true then return end

        holdoutState.phase = "result"
        holdoutState.moving = false
        holdoutState.protect = false
        holdoutDestroyPlatform()
        holdoutState.rounds += 1

        local you = type(payload.You) == "table" and payload.You or nil
        local rewards = {}
        if you and type(you.Items) == "table" then
            for _, it in ipairs(you.Items) do
                if type(it) == "table" and it.Name then
                    rewards[#rewards+1] = string.format("%s x%s", tostring(it.Name), tostring(it.Amount or 1))
                end
            end
        end
        holdoutState.resultText = string.format(
            "최근 결과: %s%s · 보상: %s",
            tostring(payload.Outcome or "?"),
            you and (you.Survived and " · 생존" or " · 사망") or "",
            #rewards > 0 and table.concat(rewards, ", ") or "없음"
        )

        task.spawn(function()
            task.wait(1.2)
            if S.holdoutFarm == true and modeResultRemote.Parent then
                pcall(function() modeResultRemote:FireServer("Ready") end)
            end
        end)
    end))
end

task.spawn(function()
    local phaseKo = { idle = "대기", loop = "회피 비행", center = "중앙 초록 원 대기", result = "결과 확인" }
    while not Hub.stopped do
        local tok = getAstroTokens()
        if tok ~= nil then
            if holdoutState.lastToken == nil then
                holdoutState.lastToken = tok
            elseif tok > holdoutState.lastToken then
                if S.holdoutFarm == true then
                    holdoutState.tokens += (tok - holdoutState.lastToken)
                end
                holdoutState.lastToken = tok
            elseif tok < holdoutState.lastToken then
                holdoutState.lastToken = tok
            end
        end

        local timerVal = tonumber(workspace.TimerWave.Value) or 0
        statSet(statHoldoutRounds, holdoutState.rounds)
        statSet(statHoldoutTokens, holdoutState.tokens)
        statSet(statHoldoutTimer, math.max(0, math.floor(timerVal)))

        local status
        if S.holdoutFarm ~= true then
            status = "OFF"
        else
            local modeVal = tostring(workspace.Mode.Value)
            status = string.format("%s · 모드 %s · W%s · T%s", phaseKo[holdoutState.phase] or holdoutState.phase, modeVal, tostring(workspace.Wave.Value), tostring(math.floor(timerVal)))
            if holdoutState.resultText ~= "" then
                status = status .. "\n" .. holdoutState.resultText
            end
        end
        textSet(holdoutInfoText, status)
        task.wait(0.5)
    end
end)

-- 정보 갱신
local frames, fpsTime = 0, tick()

task.spawn(function()
    while not Hub.stopped do
        local data = LP:FindFirstChild("_Data")
        local money = data and data:FindFirstChild("Money") and data.Money:FindFirstChild("Moneys")
        if money then statSet(statMoney, math.floor(money.Value)) end

        local waves = LP.PlayerGui:FindFirstChild("WavesGui")
        if waves then
            local frame = waves:FindFirstChild("Frame")
            if frame then
                local act = frame:FindFirstChild("TextLabel")
                local toilet = frame:FindFirstChild("Toilet left")
                local timer = frame:FindFirstChild("Timer")
                if act then
                    local n = tonumber((act.Text:gsub("%D", "")))
                    if n then statSet(statAct, n) end
                end
                if toilet then
                    local n = tonumber((toilet.Text:gsub("%D", "")))
                    if n then statSet(statToilet, n) end
                end
                if timer then
                    local n = tonumber((timer.Text:gsub("%D", "")))
                    if n then statSet(statTimer, n) end
                end
            end
        end

        frames += 1
        if tick() - fpsTime >= 1 then
            statSet(statFps, math.floor(frames / (tick() - fpsTime)))
            frames, fpsTime = 0, tick()
        end

        local ping = StatsService.Network.ServerStatsItem["Data Ping"]
        if ping then
            local ok, v = pcall(function() return ping:GetValue() end)
            if ok and type(v) == "number" then statSet(statPing, math.floor(v)) end
        end

        task.wait(0.5)
    end
end)

-- 디버그 핸들 ----------------------------------------------------------------
Hub._ui = {
    statQuestDaily = statQuestDaily,
    statQuestClaim = statQuestClaim,
    statQuestHours = statQuestHours,
    statQuestEndless = statQuestEndless,
    questInfoText = questInfoText,
    statMoney = statMoney,
    statFps = statFps,
}

-- 정리 ----------------------------------------------------------------------
function Hub.stop()
    Hub.stopped = true
    for _, c in ipairs(Hub.conns) do pcall(function() c:Disconnect() end) end
    Hub.conns = {}
    for model, obj in pairs(Hub.esp) do
        pcall(function() if obj.hl then obj.hl:Destroy() end end)
        pcall(function() if obj.bb then obj.bb:Destroy() end end)
        Hub.esp[model] = nil
    end
    for _, d in pairs(Hub.drawings) do pcall(function() d:Remove() end) end
    Hub.drawings = {}
    if farmState.tween then pcall(function() farmState.tween:Cancel() end) end
    if holdoutState.humConn then pcall(function() holdoutState.humConn:Disconnect() end) holdoutState.humConn = nil end
    holdoutState.protect = false
    holdoutState.moving = false
    holdoutDestroyPlatform()
    stopFly()
    pcall(function() window:Unload() end)
    getgenv().__BBS_HUB = nil
end

window:Notify({
    title = "BBS Hub 로드 완료",
    content = "RightShift 로 메뉴 열기/닫기",
})
