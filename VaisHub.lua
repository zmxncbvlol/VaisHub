--[[
    BBS HUB  ·  ST : Blockade Battlefront
    UI: Rayfield Gen2
    Tabs: 자동 / 전투 / ESP / 플레이어 / 자동사냥 / 자동퀘스트 / 정보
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

-- 4번: VirtualUser 안전 획득
local VirtualUser = (function()
    local ok, svc = pcall(function()
        return game:GetService("VirtualUser")
    end)
    return ok and svc or nil
end)()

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
    shopWindow = false,
    stopped = false,
}
getgenv().__BBS_HUB = Hub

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

-- 게임 자체 적 판정 모듈 (Astro/AstroV2 모드에서 세력 규칙이 뒤집히므로 그대로 사용)
local FactionSharedMod = (function()
    local m = RS:FindFirstChild("FactionShared")
    if not m then return nil end
    local ok, mod = pcall(require, m)
    if ok and type(mod) == "table" and type(mod.IsEnemy) == "function" then return mod end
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

-- 실제 적이 들어있는 폴더. workspace 직속 모델은 퀘스트 NPC/컷신용이라 제외.
local ENEMY_FOLDERS = { "Living", "AstroBodys", "Toilet" }

-- 아군/우호 모델 판별 (적 이름과 겹칠 수 있는 camera/speaker/tv는 제외)
local ALLY_NAME_KEYWORDS = {
    "ally", "friendly", "team", "base", "core", "npc",
}

local function isAllyModel(model)
    if not model then return false end
    local lowerName = string.lower(model.Name)
    for _, kw in ipairs(ALLY_NAME_KEYWORDS) do
        if lowerName:find(kw, 1, true) then
            return true
        end
    end

    for _, key in ipairs({ "Team", "Faction", "Side", "Alignment", "IsAlly", "Friendly" }) do
        local attr = model:GetAttribute(key)
        if type(attr) == "boolean" and (key == "IsAlly" or key == "Friendly") and attr == true then
            return true
        elseif type(attr) == "string" then
            local v = string.lower(attr)
            if v == "ally" or v == "friendly" or v == "player" or v == "good" then
                return true
            end
        end
    end

    local tagVal = model:FindFirstChild("Team") or model:FindFirstChild("Faction") or model:FindFirstChild("Ally")
    if tagVal and tagVal:IsA("ValueBase") then
        local v = string.lower(tostring(tagVal.Value))
        if v == "true" or v == "ally" or v == "friendly" or v == "player" then
            return true
        end
    end

    local okTags, tags = pcall(function() return model:GetTags() end)
    if okTags and type(tags) == "table" then
        for _, t in ipairs(tags) do
            local tl = string.lower(tostring(t))
            if tl == "ally" or tl == "friendly" or tl == "player" then
                return true
            end
        end
    end

    return false
end

-- Astro / AstroV2(홀드아웃) 계열 모드: 이 모드에선 Toilet 세력이 아군, Astro 세력이 적
local function isAstroFamilyMode()
    local modeInst = workspace:FindFirstChild("Mode")
    local mode = modeInst and modeInst.Value
    return mode == "Astro" or mode == "AstroV2" or workspace:FindFirstChild("AstroMode") ~= nil
end

local function isEnemyModel(model)
    if not model or model == LP.Character then return false end
    if Players:GetPlayerFromCharacter(model) then return false end
    local hum = model:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return false end
    if isAllyModel(model) then return false end
    local parent = model.Parent
    if not parent then return false end
    local inEnemyFolder = false
    for _, name in ipairs(ENEMY_FOLDERS) do
        if parent.Name == name then inEnemyFolder = true; break end
    end
    if not inEnemyFolder then return false end

    -- Astro 계열 모드에서는 게임 FactionShared.IsEnemy 결과를 따름 (아군 오인 공격 방지)
    if FactionSharedMod and isAstroFamilyMode() then
        local ch = LP.Character
        if ch then
            local ok, res = pcall(FactionSharedMod.IsEnemy, { Player = ch, Target = model })
            if ok and type(res) == "boolean" then return res end
        end
    end
    return true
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
    for _, name in ipairs(ENEMY_FOLDERS) do
        local folder = workspace:FindFirstChild(name)
        if folder then
            for _, c in ipairs(folder:GetChildren()) do
                if c:IsA("Model") then push(c) end
            end
        end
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
S.walk = S.walk or 16
S.jump = S.jump or 50

-- 속도/점프력 고정: 게임 스킬/모드가 Humanoid 속성을 되돌려도 즉시 재적용
local moveLockConns = {}
local moveLockHum = nil
local moveLockBusy = false

local function disconnectMoveLockSignals()
    for _, c in ipairs(moveLockConns) do pcall(function() c:Disconnect() end) end
    table.clear(moveLockConns)
    moveLockHum = nil
end

local function enforceMoveLock()
    if moveLockBusy or Hub.stopped then return end
    moveLockBusy = true
    local ok, err = pcall(function()
        local hum = getHumanoid()
        if not hum or hum.Health <= 0 then return end
        if moveLockHum ~= hum then
            disconnectMoveLockSignals()
            moveLockHum = hum
            for _, prop in ipairs({ "WalkSpeed", "JumpPower", "UseJumpPower", "JumpHeight" }) do
                local okSig, sig = pcall(function() return hum:GetPropertyChangedSignal(prop) end)
                if okSig and sig then
                    local okConn, conn = pcall(function()
                        return sig:Connect(function()
                            if Hub.stopped then return end
                            enforceMoveLock()
                        end)
                    end)
                    if okConn and conn then table.insert(moveLockConns, conn) end
                end
            end
        end
        if S.lockWalk == true then
            local wantWalk = tonumber(S.walk) or 16
            if wantWalk > 0 and math.abs(hum.WalkSpeed - wantWalk) > 0.001 then
                hum.WalkSpeed = wantWalk
            end
        end
        if S.lockJump == true then
            local wantJump = tonumber(S.jump) or 50
            if hum.UseJumpPower ~= true then hum.UseJumpPower = true end
            if math.abs(hum.JumpPower - wantJump) > 0.001 then hum.JumpPower = wantJump end
        end
    end)
    moveLockBusy = false
    if not ok then Hub.lastMoveLockErr = tostring(err) end
end
Hub.enforceMoveLock = enforceMoveLock

pcall(function() RunService:UnbindFromRenderStep("BBS_MOVE_LOCK") end)
pcall(function()
    RunService:BindToRenderStep("BBS_MOVE_LOCK", Enum.RenderPriority.Last.Value + 1, function()
        enforceMoveLock()
    end)
end)
track(LP.CharacterAdded:Connect(function()
    task.defer(enforceMoveLock)
end))

local function feature(key)
    return S.autoQuest == true or S[key] == true
end

local function claimOn()
    return S.autoQuest == true or S.autoClaim ~= false
end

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
    description = "준비 페이즈 시작 후 25초 뒤 GetReadyRemote(\"1\", true) 전송(필요 시 재시도). ChrGUI가 열려 있으면 \"2\"도 주기적으로 전송.",
    value = false,
    callback = function(v) S.autoReady = v end,
})
autoTab:CreateButton({
    name = "수동 레디 전송 (1/2)",
    description = "지금 바로 레디 리모트(1,2 + Ready/GetReady) 강제 전송.",
    callback = function()
        local rem = RS:FindFirstChild("GetReadyRemote")
        if rem and rem:IsA("RemoteEvent") then
            pcall(function() rem:FireServer("1", true) end)
            pcall(function() rem:FireServer("2", true) end)
        end
        for _, name in ipairs({"Ready", "GetReady"}) do
            local rf = RS:FindFirstChild(name)
            if rf and rf:IsA("RemoteFunction") then
                pcall(function() rf:InvokeServer("1", true) end)
                pcall(function() rf:InvokeServer("2", true) end)
            end
        end
        window:Toast({ title = "레디 전송", content = "1/2 전송 시도함" })
    end,
})

autoTab:CreateToggle({
    name = "자동 스킵 웨이브",
    description = "게임 자체 설정(SetSettingAutoSkipWave)을 켠다.",
    value = false,
    callback = function(v)
        S.autoSkip = v
        pcall(function() RS.SetSettingAutoSkipWave:FireServer(v) end)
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
    Normal = "노말 (보통 난이도)", Hard = "하드 (어려움)", VeryHard = "베리 하드 (매우 어려움)",
    Insane = "인세인 (미침)", Nightmare = "나이트메어 (악몽)", ThunderStorm = "썬더스톰 (뇌우)",
    RestartGame = "게임 재시작 투표", BossRush = "보스 러시", Zombie = "좀비",
    Custom = "커스텀 (사용자 지정)", Christmas = "크리스마스", NoLightInTheSky = "하늘에 빛 없음",
    Hell = "헬 (지옥)", DarkDimension = "다크 디멘션 (어둠 차원)", Astro = "아스트로",
    AstroV2 = "아스트로 V2", ZombieV2 = "좀비 V2", ["100MVisit"] = "1억 방문 기념",
    BattleArmorAct1 = "배틀 아머 Act 1", Soundwave = "사운드웨이브", Halloween = "핼로윈",
}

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

local defaultVote = voteRaw["노말 (보통 난이도) · Normal"] and "Normal" or voteOptions[1]
local defaultVoteLabel = voteKo[defaultVote] and (voteKo[defaultVote] .. " · " .. defaultVote) or defaultVote
S.voteMode = defaultVote

autoTab:CreateDropdown({
    name = "투표할 모드 (한국어)",
    description = "실제로 투표 가능한 모드만 표시. 서버엔 원래 이름으로 전송.",
    options = voteLabels,
    value = defaultVoteLabel,
    callback = function(v) S.voteMode = voteRaw[v] or v end,
})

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
    callback = function(v) S.autoVote = v end,
})

autoTab:CreateSection({ name = "홀드아웃 (Invasion Holdout)" })

autoTab:CreateToggle({
    name = "홀드아웃 자동 파밍",
    description = "AstroV2 자동 투표·레디 → 회피 비행 → 중앙 이동 → 결과 확인 반복.",
    value = false,
    callback = function(v) S.holdoutFarm = v end,
})

local statHoldoutRounds = autoTab:CreateStat({ name = "완료 라운드", value = 0 })
local statHoldoutTokens = autoTab:CreateStat({ name = "획득 Astro Token", value = 0 })
local statHoldoutTimer = autoTab:CreateStat({ name = "남은 타이머", value = 0 })
local holdoutInfoText = autoTab:CreateText({ name = "홀드아웃 상태", text = "OFF" })

autoTab:CreateSection({ name = "헬리콥터 상점 · 타이탄 소환" })

autoTab:CreateToggle({
    name = "상점 자동 구매",
    description = "헬리콥터 상점(003-A)이 열려 있을 때 아래에서 켠 타이탄 요청 아이템을 자동 구매. 우선순위: 스페셜 → 일반 → 세미.",
    value = false,
    callback = function(v) S.shopAutoBuy = v end,
})
autoTab:CreateToggle({
    name = "└ 일반 타이탄 요청 (Titan-Request · 2,200 C)",
    value = false,
    callback = function(v) S.buyTitanNormal = v end,
})
autoTab:CreateToggle({
    name = "└ 스페셜 타이탄 요청 (SpecialTitan-Request · 7,000 C)",
    value = false,
    callback = function(v) S.buyTitanSpecial = v end,
})
autoTab:CreateToggle({
    name = "└ 세미 타이탄 요청 (SemiTitan-Request · 1,750 C)",
    value = false,
    callback = function(v) S.buyTitanSemi = v end,
})
autoTab:CreateToggle({
    name = "요청 아이템 자동 사용 (클릭)",
    description = "가방에 있는 타이탄 요청 아이템을 장착 후 클릭해서 자동 소환 (우선순위: 스페셜 → 일반 → 세미). 클릭이 막히면 리모트로 대체.",
    value = false,
    callback = function(v) S.autoUseTitan = v end,
})
Hub._shopUI = {
    buyCount = autoTab:CreateStat({ name = "구매 횟수", value = 0 }),
    useCount = autoTab:CreateStat({ name = "사용 횟수", value = 0 }),
}
Hub._shopUI.info = autoTab:CreateText({ name = "상점 / 소환 상태", text = "OFF" })

autoTab:CreateSection({ name = "기타" })

autoTab:CreateToggle({
    name = "안티 AFK",
    value = true,
    callback = function(v) S.antiAfk = v end,
})

-- 전투 ----------------------------------------------------------------------
local combatTab = window:CreateTab({ name = "전투", icon = 84750991656135 })
combatTab:CreateSection({ name = "에임" })

combatTab:CreateToggle({ name = "에임 어시스트", description = "FOV 안의 가장 가까운 적에게 카메라를 부드럽게 고정.", value = false, callback = function(v) S.aim = v end })
combatTab:CreateToggle({ name = "머리 조준", value = true, callback = function(v) S.aimHead = v end })
combatTab:CreateSlider({ name = "FOV", flag = "AimFovDeg", range = { 10, 360 }, increment = 5, value = 90, suffix = "°", callback = function(v) S.aimFov = v end })
combatTab:CreateSlider({ name = "부드러움", range = { 0, 100 }, increment = 1, value = 35, suffix = "%", callback = function(v) S.aimSmooth = v end })
combatTab:CreateToggle({ name = "자동 사격", description = "조준 대상이 FOV 안에 있으면 마우스 왼쪽 클릭.", value = false, callback = function(v) S.autoShoot = v end })
combatTab:CreateToggle({ name = "FOV 원 표시", flag = "FovCircleToggle", value = true, callback = function(v) S.fovCircle = v end })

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
espTab:CreateToggle({ name = "체력 / 거리 표시", value = true, callback = function(v) S.espInfo = v end })
espTab:CreateSlider({ name = "최대 거리", range = { 50, 2000 }, increment = 50, value = 600, suffix = "m", callback = function(v) S.espDist = v end })
espTab:CreateColorPicker({ name = "적 색상", color = Color3.fromRGB(255, 70, 70), callback = function(color) S.espColor = color end })

-- 플레이어 ------------------------------------------------------------------
local playerTab = window:CreateTab({ name = "플레이어", icon = 85925158736685 })
playerTab:CreateSection({ name = "이동" })

playerTab:CreateSlider({ name = "걷기 속도", range = { 16, 200 }, increment = 1, value = 16, callback = function(v)
    S.walk = v
    local hum = getHumanoid()
    if hum then hum.WalkSpeed = v end
    enforceMoveLock()
end })
playerTab:CreateToggle({ name = "속도 고정", description = "스킬/게임이 속도를 되돌려도 설정한 걷기 속도를 계속 유지.", value = false, callback = function(v)
    S.lockWalk = v
    local hum = getHumanoid()
    if hum then
        if v then enforceMoveLock() else hum.WalkSpeed = 16 end
    end
end })
playerTab:CreateSlider({ name = "점프력", range = { 50, 300 }, increment = 5, value = 50, callback = function(v)
    S.jump = v
    local hum = getHumanoid()
    if hum then hum.UseJumpPower = true; hum.JumpPower = v end
    enforceMoveLock()
end })
playerTab:CreateToggle({ name = "점프력 고정", description = "설정한 점프력을 계속 유지.", value = false, callback = function(v)
    S.lockJump = v
    local hum = getHumanoid()
    if hum then
        if v then enforceMoveLock() else hum.UseJumpPower = true; hum.JumpPower = 50 end
    end
end })
playerTab:CreateToggle({ name = "플라이", value = false, callback = function(v) S.fly = v end })
playerTab:CreateSlider({ name = "플라이 속도", range = { 20, 300 }, increment = 5, value = 80, callback = function(v) S.flySpeed = v end })

playerTab:CreateSection({ name = "생존" })
playerTab:CreateToggle({ name = "갓 모드", description = "체력이 HP 기준 이하가 되면 즉시 0으로 만들어 부활 판정 유도.", value = false, callback = function(v) S.godMode = v end })
playerTab:CreateSlider({ name = "HP 기준", description = "체력이 이 비율(%) 이하가 되면 즉시 HP를 0으로.", range = { 1, 100 }, increment = 1, value = 99, suffix = "%", callback = function(v) S.godHp = v end })
playerTab:CreateToggle({ name = "보이드 방지", description = "맵 아래로 떨어지면 마지막 안전 위치로 되돌림.", value = false, callback = function(v) S.antiVoid = v end })
playerTab:CreateToggle({ name = "플링 방지", description = "비정상적으로 큰 속도를 즉시 0으로 리셋.", value = false, callback = function(v) S.antiFling = v end })
playerTab:CreateToggle({ name = "자동 아이템 줍기", description = "주변 DroppedItems에 터치 판정을 보내 자동 획득 시도.", value = false, callback = function(v) S.autoPickup = v end })

playerTab:CreateSection({ name = "기타" })
playerTab:CreateToggle({ name = "노클립", value = false, callback = function(v) S.noclip = v end })
playerTab:CreateToggle({ name = "무한 점프", value = false, callback = function(v) S.infJump = v end })
playerTab:CreateToggle({
    name = "풀브라이트",
    value = false,
    callback = function(v)
        S.fullbright = v
        if v then
            S._bright = {
                Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime,
                FogEnd = Lighting.FogEnd, Ambient = Lighting.Ambient, OutdoorAmbient = Lighting.OutdoorAmbient,
            }
            Lighting.Brightness = 2; Lighting.ClockTime = 14; Lighting.FogEnd = 1e6
            Lighting.Ambient = Color3.fromRGB(178, 178, 178); Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
        elseif S._bright then
            Lighting.Brightness = S._bright.Brightness; Lighting.ClockTime = S._bright.ClockTime
            Lighting.FogEnd = S._bright.FogEnd; Lighting.Ambient = S._bright.Ambient
            Lighting.OutdoorAmbient = S._bright.OutdoorAmbient; S._bright = nil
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
        hum.PlatformStand = false; hum.Sit = false; hum.AutoRotate = true
        if hum.WalkSpeed <= 0 then hum.WalkSpeed = S.walk or 16 end
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.Running) end)
    end
    if hrp then
        hrp.AssemblyLinearVelocity = Vector3.zero; hrp.AssemblyAngularVelocity = Vector3.zero
    end
    return true
end

local farmTab = window:CreateTab({ name = "자동사냥", icon = 84750991656135 })
farmTab:CreateSection({ name = "Core Farm Settings" })
farmTab:CreateToggle({ name = "자동 사냥", description = "주변 적을 자동으로 추적하고 공격.", value = false, callback = function(v) S.autoFarm = v end })

local FARM_MODES = { ["Tween (부드럽게 이동)"] = "tween", ["Teleport (즉시 이동)"] = "teleport" }
farmTab:CreateDropdown({ name = "이동 모드", description = "Tween은 부드럽게, Teleport는 순간이동.", options = { "Tween (부드럽게 이동)", "Teleport (즉시 이동)" }, value = "Tween (부드럽게 이동)", callback = function(v) S.farmMode = FARM_MODES[v] or "tween" end })
farmTab:CreateSlider({ name = "이동 속도", description = "적 사이를 이동하는 속도.", range = { 20, 5000 }, increment = 10, value = 100, callback = function(v) S.farmSpeed = v end })
farmTab:CreateToggle({ name = "평타 신호 직접 전송", description = "마우스 클릭 대신 게임 M1과 같은 LMB 리모트를 보냄.", value = true, callback = function(v) S.directM1 = v end })

farmTab:CreateSection({ name = "Skill Keybinds" })
farmTab:CreateDropdown({ name = "자동 스킬 키", description = "전투 중 자동으로 누를 키.", options = { "전체 (All)", "Q", "E", "R", "T", "Y", "F", "G", "H", "Z", "X", "C", "V", "B" }, value = "전체 (All)", callback = function(v) S.skillKey = (v == "전체 (All)") and "ALL" or v end })
farmTab:CreateToggle({ name = "자동 스킬 사용", description = "선택한 스킬 키를 계속 누름.", value = false, callback = function(v) S.autoSkills = v end })
farmTab:CreateToggle({ name = "자동 사냥과 스킬 연동", description = "자동 사냥이 적을 추적 중일 때만 스킬을 누름.", value = false, callback = function(v) S.syncSkills = v end })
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
        S.autoQuest = v; S.autoCharQuest = v
        window:Toast({ title = v and "잠수 올인원 ON" or "잠수 올인원 OFF", content = v and "레디/투표/사냥/스킬/생존/자동 수령 실행 중" or "개별 토글 상태로 복귀" })
    end,
})
questTab:CreateToggle({ name = "보상 자동 수령 (일일 + 마일스톤)", description = "일일 보상 및 마스터리·플레이타임·엔드리스 마일스톤 자동 수령.", value = true, callback = function(v) S.autoClaim = v end })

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

questTab:CreateToggle({ name = "캐릭터 미션 자동 대화", description = "미시작/완료 보고 NPC 자동 대화.", value = false, callback = function(v) S.autoCharQuest = v end })

Hub._charStats = { statCharTotal, statCharActive, statCharReady, statCharDone }
Hub._charInfoText = charInfoText

local questState = { claimable = 0, dailyDone = 0, dailyNeed = 3, lastMsg = "없음" }
local DAILY_KO = {
    kill150 = "적 150명 처치", kill400 = "적 400명 처치", boss3 = "보스 3마리 처치",
    wave15 = "웨이브 15개 클리어", wave40 = "웨이브 40개 클리어", cash15k = "캐시 15,000 획득",
    xp500 = "마스터리 XP 500 획득", play30 = "30분 플레이", clear1 = "아무 모드 1회 클리어",
}

local function getQuestClient() return QuestClientMod end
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
            if res.Ok then claimed += 1; questState.lastMsg = "일일 보상 수령 완료"; task.wait(0.2)
            else questState.lastMsg = "일일: " .. tostring(res.Message or "실패") end
        end
    end

    for _, kind in ipairs({ "Mastery", "Playtime", "Endless" }) do
        local okM, list = pcall(function() return QC.milestones(kind) end)
        if okM and type(list) == "table" then
            for _, m in ipairs(list) do
                if m.Status == "Ready" and m.Id then
                    local res = questInvoke("Claim", m.Id)
                    if res.Ok then claimed += 1; questState.lastMsg = string.format("%s 보상 수령 (%s)", kind, tostring(m.Id))
                    else questState.lastMsg = string.format("%s: %s", kind, tostring(res.Message or "실패")) end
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

-- 2번: Heartbeat UI 갱신 + 별도 task.spawn & claimBusy 락으로 분리
local questBusy = false
local claimBusy = false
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
            if okC then questState.claimable = tonumber(c) or 0; statSet(statQuestClaim, questState.claimable) end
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

            if claimOn() and not claimBusy and tick() - (Hub.lastClaimTry or 0) > 4 then
                Hub.lastClaimTry = tick()
                claimBusy = true
                task.spawn(function()
                    local okClaim, errClaim = pcall(function()
                        local n = claimQuests()
                        if n > 0 then
                            local okC2, c2 = pcall(function() return QC.claimable() end)
                            if okC2 then
                                questState.claimable = tonumber(c2) or 0
                                statSet(statQuestClaim, questState.claimable)
                            end
                        end
                    end)
                    if not okClaim then Hub.lastClaimErr = tostring(errClaim) end
                    claimBusy = false
                end)
            end
        else
            textSet(questInfoText, "퀘스트 데이터 로딩 중...")
        end
    end)
    if not qok then Hub.lastQuestErr = tostring(qerr) end
    questBusy = false
end))

-- 캐릭터 미션 엔진 ----------------------------------------------------------
local function getMissionCatalog() return MissionCatalogMod end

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
                if okP then info.done = tonumber(d) or 0; info.total = tonumber(t) or 0
                else info.err = tostring(d) end
            end
        else info.err = tostring(isC) end
    end
    return info
end

local function refreshCharMissions()
    local mod = getMissionCatalog()
    if not mod then textSet(charInfoText, "캐릭터 미션 데이터 로딩 중..."); return end
    local nTotal, nActive, nReady, nDone = 0, 0, 0, 0
    local lines = { "캐릭터 미션 " .. tostring(#(mod.List or {})) .. "개" }
    for _, m in ipairs(mod.List or {}) do
        nTotal += 1
        local info = charMissionInfo(m)
        if not info then table.insert(lines, string.format("%s : ? (데이터 오류)", tostring(m.Id)))
        elseif info.err and not info.active and not info.complete then table.insert(lines, string.format("%s %s : ? (%s)", tostring(m.Id), tostring(m.Title), tostring(info.err)))
        elseif info.complete then nDone += 1; table.insert(lines, string.format("%s %s : 완료", tostring(m.Id), tostring(m.Title)))
        elseif not info.active then table.insert(lines, string.format("%s %s : 미시작 (TALK TO %s)", tostring(m.Id), tostring(m.Title), tostring(m.Npc)))
        else
            nActive += 1
            local ready = (info.total <= 0) or (info.done >= info.total)
            if info.err then table.insert(lines, string.format("%s %s : ?/%s (Npc %s)", tostring(m.Id), tostring(m.Title), tostring(info.total), tostring(m.Npc)))
            elseif ready then nReady += 1; table.insert(lines, string.format("%s %s : 준비 - RETURN TO %s", tostring(m.Id), tostring(m.Title), tostring(m.Npc)))
            else table.insert(lines, string.format("%s %s : %d/%d (Npc %s)", tostring(m.Id), tostring(m.Title), info.done, info.total, tostring(m.Npc))) end
        end
    end
    statSet(statCharTotal, nTotal); statSet(statCharActive, nActive); statSet(statCharReady, nReady); statSet(statCharDone, nDone)
    textSet(charInfoText, table.concat(lines, "\n"))
end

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
            elseif nameLower:find(a, 1, true) or a:find(nameLower, 1, true) then bestA = math.max(bestA, 70) end
        end
        if bestA > 0 then return bestA end
        local hits, total = 0, 0
        for token in string.gmatch(needle, "%S+") do
            if #token >= 3 then total += 1; if nameLower:find(token, 1, true) then hits += 1 end end
        end
        if total >= 2 and hits >= math.max(2, total - 1) then return 40 + hits end
        return 0
    end
    local best, bestScore = nil, -1
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("Model") then
            local s = scoreName(string.lower(d.Name))
            if s > 0 then
                local hasPrompt = false
                for _, c in ipairs(d:GetDescendants()) do
                    if c:IsA("ProximityPrompt") then hasPrompt = true break end
                end
                local score = s + (hasPrompt and 20 or 0)
                if score > bestScore then best, bestScore = d, score; if score >= 120 then break end end
            end
        end
    end
    return best
end

local function findNpcPrompt(model)
    if not model then return nil end
    for _, d in ipairs(model:GetDescendants()) do if d:IsA("ProximityPrompt") and d.Enabled then return d end end
    for _, d in ipairs(model:GetDescendants()) do if d:IsA("ProximityPrompt") then return d end end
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
    return ok and pos or nil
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
            if npcPos then hrp.CFrame = CFrame.new(npcPos + Vector3.new(0, 2, -5)); task.wait(0.35) end
            if typeof(fireproximityprompt) == "function" then
                local okf = pcall(function() fireproximityprompt(prompt) end)
                if okf then task.wait(0.2); return end
            end
            prompt:InputHoldBegin(); task.wait(0.35); prompt:InputHoldEnd()
        end)
        if not ok then warn("[BBS Hub] 대화 트리거 실패: " .. tostring(err)) end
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
            if (not info.active) or ready then
                local last = lastTalk[m.Id]
                if last == nil or tick() - last > 6 then
                    lastTalk[m.Id] = tick()
                    local model = findNpcModel(m.Npc)
                    local prompt = model and findNpcPrompt(model)
                    if prompt then talkToPrompt(prompt, model) end
                end
            end
        end
    end
end

local nextCharPoll = 0
track(RunService.Heartbeat:Connect(function()
    if Hub.stopped then return end
    local now = os.clock()
    if now < nextCharPoll then return end
    nextCharPoll = now + 0.5
    local ok, err = pcall(function()
        refreshCharMissions()
        if S.autoQuest == true or S.autoCharQuest == true then autoTalkToMissions() end
    end)
    if not ok then Hub.lastCharErr = tostring(err) end
end))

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
local jobText = infoTab:CreateText({ name = "Job ID", text = game.JobId ~= "" and game.JobId or "(Studio / 비공개)" })
infoTab:CreateButton({ name = "Job ID 복사", callback = function()
    local text = string.format("%s | place %d", game.JobId, game.PlaceId)
    if setclipboard then setclipboard(text); window:Toast({ title = "복사 완료", content = text }) end
end })
infoTab:CreateButton({ name = "서버 리조인", callback = function() pcall(function() TeleportService:Teleport(game.PlaceId, LP) end) end })

local function toggleWindow()
    local ok = pcall(function() window:ToggleHide() end)
    if not ok then pcall(function() window:SetVisible(not window.Visible) end) end
end

track(UIS.InputBegan:Connect(function(input, processed)
    if processed then return end
    if input.KeyCode == Enum.KeyCode.RightShift then toggleWindow() end
end))

-- 루프 ----------------------------------------------------------------------
task.spawn(function()
    while not Hub.stopped do
        Hub.targets = collectTargets()
        task.wait(0.35)
    end
end)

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
                        hl.Name = "BBS_ESP"; hl.FillColor = S.espColor or Color3.fromRGB(255, 70, 70)
                        hl.OutlineColor = Color3.fromRGB(255, 255, 255); hl.FillTransparency = 0.55
                        hl.OutlineTransparency = 0; hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                        hl.Adornee = model; hl.Parent = model

                        local bb = Instance.new("BillboardGui")
                        bb.Name = "BBS_ESP_BB"; bb.Size = UDim2.fromOffset(190, 46)
                        bb.StudsOffset = Vector3.new(0, 2.6, 0); bb.AlwaysOnTop = true; bb.MaxDistance = maxDist
                        local head = model:FindFirstChild("Head") or t.root
                        bb.Adornee = head; bb.Parent = head

                        local label = Instance.new("TextLabel")
                        label.BackgroundTransparency = 1; label.Size = UDim2.fromScale(1, 0.55)
                        label.Font = Enum.Font.GothamBold; label.TextScaled = true
                        label.TextColor3 = Color3.new(1, 1, 1); label.TextStrokeTransparency = 0.35
                        label.Text = model.Name; label.Parent = bb

                        local sub = Instance.new("TextLabel")
                        sub.BackgroundTransparency = 1; sub.Position = UDim2.fromScale(0, 0.55)
                        sub.Size = UDim2.fromScale(1, 0.45); sub.Font = Enum.Font.Gotham; sub.TextScaled = true
                        sub.TextColor3 = Color3.fromRGB(255, 220, 120); sub.TextStrokeTransparency = 0.4
                        sub.Text = ""; sub.Parent = bb

                        obj = { hl = hl, bb = bb, label = label, sub = sub }
                        Hub.esp[model] = obj
                    end
                    local dist = (t.root.Position - origin).Magnitude
                    local visible = dist <= maxDist
                    obj.hl.Enabled = visible; obj.bb.Enabled = visible
                    obj.hl.FillColor = S.espColor or Color3.fromRGB(255, 70, 70)
                    obj.bb.MaxDistance = maxDist
                    obj.sub.Text = S.espInfo and string.format("%d HP  ·  %dm", math.max(0, math.floor(t.hum.Health)), math.floor(dist)) or ""
                end
            end
            for model in pairs(Hub.esp) do
                if not alive[model] then clearEsp(model) end
            end
        end
        task.wait(0.2)
    end
end)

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
        local dir = pos - camPos
        local dist = dir.Magnitude
        if dist > 1 and dist < (S.espDist or 600) then
            local ang = math.deg(math.acos(math.clamp(dir.Unit:Dot(look), -1, 1)))
            if ang <= fov / 2 and dist < bestDist then best, bestDist = pos, dist end
        end
    end
    return best
end

local function hitTarget()
    if S.autoShoot ~= true then return end
    local target = getAimTarget()
    if target then
        if S.autoShootFacing ~= false then
            local hrp = getHRP()
            if hrp then hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(target.X, hrp.Position.Y, target.Z)) end
        end
        if tick() - lastShoot > 0.12 then lastShoot = tick(); doM1() end
    end
end

track(RunService.RenderStepped:Connect(function()
    if Hub.stopped or not (S.aim or S.autoShoot) then return end
    local target = getAimTarget()
    if not target then return end
    if S.aim then
        local camPos = Camera.CFrame.Position
        local goal = CFrame.lookAt(camPos, target)
        local smooth = 1 - math.clamp((S.aimSmooth or 35) / 100, 0, 0.98)
        Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(smooth * 0.25, 0.02, 1))
    end
    if S.autoShoot then hitTarget() end
end))

if Drawing then
    local circle = Drawing.new("Circle")
    circle.Visible = false; circle.Thickness = 1.5; circle.Filled = false
    circle.Color = Color3.fromRGB(120, 220, 255); circle.Transparency = 0.6
    Hub.drawings.circle = circle

    track(RunService.RenderStepped:Connect(function()
        if Hub.stopped then return end
        if S.fovCircle then
            local fov = S.aimFov or 90
            local vp = Camera.ViewportSize
            circle.Visible = true; circle.Position = vp / 2
            circle.Radius = math.tan(math.rad(fov / 2)) / math.tan(math.rad(Camera.FieldOfView / 2)) * (vp.Y / 2)
        else
            circle.Visible = false
        end
    end))
end

local flyBV, flyBG
local function stopFly()
    if flyBV then flyBV:Destroy(); flyBV = nil end
    if flyBG then flyBG:Destroy(); flyBG = nil end
    local hum = getHumanoid()
    if hum then hum.PlatformStand = false end
end

task.spawn(function()
    while not Hub.stopped do
        if S.fly then
            local hrp, hum = getHRP(), getHumanoid()
            if hrp and hum then
                if not flyBV then
                    flyBV = Instance.new("BodyVelocity"); flyBV.Name = "BBS_FLY"; flyBV.MaxForce = Vector3.new(1e5, 1e5, 1e5); flyBV.Velocity = Vector3.zero; flyBV.Parent = hrp
                    flyBG = Instance.new("BodyGyro"); flyBG.Name = "BBS_FLY"; flyBG.MaxTorque = Vector3.new(1e5, 1e5, 1e5); flyBG.P = 1000; flyBG.Parent = hrp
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

task.spawn(function()
    while not Hub.stopped do
        if S.noclip then
            local ch = getChar()
            if ch then for _, p in ipairs(ch:GetDescendants()) do if p:IsA("BasePart") then p.CanCollide = false end end end
        end
        task.wait(0.2)
    end
end)

local safePos = nil
track(RunService.Heartbeat:Connect(function()
    if Hub.stopped then return end
    enforceMoveLock()
    local ch = getChar()
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not (hum and hrp) then return end

    if feature("godMode") and hum.MaxHealth > 0 and hum.Health > 0 then
        if (hum.Health / hum.MaxHealth * 100) <= (S.godHp or 99) then hum.Health = 0 end
    end
    if hrp.Position.Y > -100 and hum.FloorMaterial ~= Enum.Material.Air then safePos = hrp.Position end
    if feature("antiVoid") and safePos and hrp.Position.Y < (S.voidY or -300) then hrp.CFrame = CFrame.new(safePos + Vector3.new(0, 5, 0)) end
    if feature("antiFling") and hrp.AssemblyLinearVelocity.Magnitude > 900 then hrp.AssemblyLinearVelocity = Vector3.zero end
end))

-- 6번: firetouchinterest 존재 여부 가드 추가
task.spawn(function()
    while not Hub.stopped do
        if feature("autoPickup") then
            local hrp = getHRP()
            local items = workspace:FindFirstChild("DroppedItems")
            if hrp and items and typeof(firetouchinterest) == "function" then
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

track(UIS.JumpRequest:Connect(function()
    if S.infJump then local hum = getHumanoid(); if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end end
end))

-- 4번: 로컬 VirtualUser 사용
track(LP.Idled:Connect(function()
    if not (S.antiAfk ~= false or S.autoQuest == true) then return end
    if not VirtualUser then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

local lastVote, readyPhaseActive, readyPhaseAt, lastReady1, lastReady2, menuWasOpen = 0, false, 0, 0, 0, false
local READY_DELAY = 25

task.spawn(function()
    while not Hub.stopped do
        local now = tick()
        local pg = LP.PlayerGui
        local playGui = pg:FindFirstChild("Play")
        local wavesGui = pg:FindFirstChild("WavesGui")
        local inReadyPhase = playGui ~= nil and playGui.Enabled == true
        if inReadyPhase and not readyPhaseActive then
            readyPhaseActive = true
            readyPhaseAt = now
            lastReady1 = 0
        elseif not inReadyPhase and readyPhaseActive then
            readyPhaseActive = false
            lastReady1 = 0
        end

        local function fireReady(which)
            local rem = RS:FindFirstChild("GetReadyRemote")
            if rem and rem:IsA("RemoteEvent") then
                pcall(function() rem:FireServer(which, true) end)
            end
            -- 일부 버전 호환: RemoteFunction Ready/GetReady 도 시도
            local rf = RS:FindFirstChild("Ready")
            if rf and rf:IsA("RemoteFunction") then
                pcall(function() rf:InvokeServer(which, true) end)
            end
            local gf = RS:FindFirstChild("GetReady")
            if gf and gf:IsA("RemoteFunction") then
                pcall(function() gf:InvokeServer(which, true) end)
            end
        end

        local holdoutOn = S.holdoutFarm == true
        local wantReady = feature("autoReady") or holdoutOn
        if wantReady and readyPhaseActive and now - readyPhaseAt >= READY_DELAY and now - lastReady1 >= 3 then
            lastReady1 = now
            fireReady("1")
        end

        local chrGui = pg:FindFirstChild("ChrGUI")
        local menuOpen = chrGui ~= nil and chrGui.Enabled == true
        if wantReady and menuOpen and now - lastReady2 >= 3 then
            lastReady2 = now
            fireReady("2")
            task.delay(0.15, function()
                if Hub.stopped then return end
                fireReady("1")
            end)
        end
        menuWasOpen = menuOpen

        if S.autoSkip then
            local skipRemote = RS:FindFirstChild("SetSettingAutoSkipWave")
            if skipRemote then pcall(function() skipRemote:FireServer(true) end) end
        end

        if feature("autoVote") or holdoutOn then
            local mode = holdoutOn and "AstroV2" or (S.voteMode or "Normal")
            local voteRemote = RS:FindFirstChild("Vote")
            if voteRemote and now - lastVote > 1.5 and isVoteCardVisible(mode) then
                lastVote = now
                pcall(function() voteRemote:FireServer(mode) end)
            end
        end
        task.wait(1)
    end
end)

local hubGuiCache, hubHitCache, hubHitCacheAt = nil, {}, 0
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
    return g or fromRoot(game:GetService("CoreGui"))
end

mouseOverGui = function()
    local m = UIS:GetMouseLocation()
    local x, y = m.X, m.Y
    local ok, objs = pcall(function() return LP.PlayerGui:GetGuiObjectsAtPosition(x, y) end)
    if ok and objs then
        for _, o in ipairs(objs) do
            if o:IsA("GuiButton") or o:IsA("TextBox") or o:IsA("ScrollingFrame") or o.Active then return true end
        end
    end
    if not hubGuiCache or not hubGuiCache.Parent then hubGuiCache = findHubScreenGui(); hubHitCacheAt = 0 end
    if hubGuiCache and hubGuiCache.Enabled then
        if tick() - hubHitCacheAt > 1 then
            hubHitCacheAt = tick(); hubHitCache = {}
            for _, d in ipairs(hubGuiCache:GetDescendants()) do
                if d:IsA("GuiObject") and (d:IsA("GuiButton") or d:IsA("TextBox") or d:IsA("ScrollingFrame") or d.Active) then
                    table.insert(hubHitCache, d)
                end
            end
        end
        for _, d in ipairs(hubHitCache) do
            if d.Parent and d.Visible then
                local ap, asz = d.AbsolutePosition, d.AbsoluteSize
                if x >= ap.X and x <= ap.X + asz.X and y >= ap.Y and y <= ap.Y + asz.Y then return true end
            end
        end
    end
    return false
end
Hub.mouseOverGui = mouseOverGui

-- 헬리콥터 상점 자동 구매 / 타이탄 요청 자동 사용 -----------------------------
do
    local REQ_ITEMS = {
        { name = "SpecialTitan-Request", label = "스페셜", ko = "스페셜 타이탄 요청", flag = "buyTitanSpecial", remote = "SpecialRequest", scripted = true, fallbackPrice = 7000 },
        { name = "Titan-Request", label = "일반", ko = "일반 타이탄 요청", flag = "buyTitanNormal", remote = "RequestTitan", scripted = true, fallbackPrice = 2200 },
        { name = "SemiTitan-Request", label = "세미", ko = "세미 타이탄 요청", flag = "buyTitanSemi", remote = "SemiRequestTitan", scripted = false, fallbackPrice = 1750 },
    }

    local gunsMod = RS:FindFirstChild("GunsModule")
    if gunsMod then
        local ok, mod = pcall(require, gunsMod)
        gunsMod = (ok and type(mod) == "table") and mod or nil
    end

    local function priceOf(name, frame)
        local p
        if gunsMod and gunsMod.PriceForItem then
            local ok, v = pcall(function() return gunsMod.PriceForItem(name) end)
            if ok then p = tonumber(v) end
        end
        if not p and frame then
            local cost = frame:FindFirstChild("cost")
            if cost and cost:IsA("TextLabel") then p = tonumber(cost.Text:match("[%d%.]+")) end
        end
        if not p then
            for _, it in ipairs(REQ_ITEMS) do
                if it.name == name then p = it.fallbackPrice end
            end
        end
        return p
    end

    local function moneyNow()
        local data = LP:FindFirstChild("_Data")
        local m = data and data:FindFirstChild("Money") and data.Money:FindFirstChild("Moneys")
        return m and tonumber(m.Value) or nil
    end

    local function findHeldTool(name)
        local bp = LP:FindFirstChild("Backpack")
        local t = bp and bp:FindFirstChild(name)
        if t and t:IsA("Tool") then return t end
        local ch = LP.Character
        t = ch and ch:FindFirstChild(name)
        if t and t:IsA("Tool") then return t end
        return nil
    end

    local function getShopGui()
        local pg = LP:FindFirstChild("PlayerGui")
        local sg = pg and pg:FindFirstChild("003-A")
        if sg and sg:IsA("ScreenGui") then return sg end
        return nil
    end

    local function getHeliShopPart()
        local hs = workspace:FindFirstChild("HelicopterShop")
        local sx = hs and hs:FindFirstChild("ShopXDD")
        local p = sx and sx:FindFirstChild("PartForShop")
        if p and p:IsA("BasePart") and p.Position.Magnitude > 10 then return p end
        local handle = hs and hs:FindFirstChild("Handle")
        if handle and handle:IsA("BasePart") and handle.Position.Magnitude > 10 then return handle end
        return nil
    end

    local function shopMoveToHeli()
        local hs = Hub.holdoutState
        local fs = Hub.farmState
        if hs and hs.moving then Hub.shopTraveling = false; return false, "홀드아웃 이동 중" end
        local hrp = getHRP()
        local hum = getHumanoid()
        local part = getHeliShopPart()
        if not part then Hub.shopTraveling = false; return false, "헬기 상점 미도착" end
        if not (hrp and hum and hum.Health > 0) then Hub.shopTraveling = false; return false, "캐릭터 없음" end
        local targetPos = part.Position + Vector3.new(0, 4, 0)
        local dist = (hrp.Position - targetPos).Magnitude
        if dist <= 12 then
            Hub.shopTraveling = false
            return true, "상점 근처 도착"
        end
        Hub.shopTraveling = true
        hrp.CFrame = CFrame.new(targetPos)
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        return true, "헬기 상점으로 텔레포트"
    end

    local function getShopFrame(sg, name)
        local main = sg:FindFirstChild("Main")
        local sf = main and main:FindFirstChild("ScrollingFrame")
        local misc = sf and sf:FindFirstChild("Misc")
        local frame = misc and misc:FindFirstChild(name)
        if not (frame and frame:IsA("GuiObject")) then return nil, "상점에 항목 없음" end
        if not frame.Visible then return nil, "항목 숨김(캐릭터/날씨/모드 제한)" end
        local buy = frame:FindFirstChild("Buy")
        if not (buy and buy:IsA("GuiButton")) then return nil, "구매 버튼 없음" end
        return frame, nil
    end

    -- 클릭 안전 지점 탐색 (채팅/툴바/상점 버튼/허브 창을 피해서 클릭) ------------
    local hubBlockRect, hubBlockAt = nil, 0
    local function insideHubWindow(x, y)
        local now = tick()
        if now - hubBlockAt > 1 then
            hubBlockAt = now
            hubBlockRect = nil
            if not hubGuiCache or not hubGuiCache.Parent then hubGuiCache = findHubScreenGui() end
            if hubGuiCache and hubGuiCache.Enabled then
                local x1, y1, x2, y2 = math.huge, math.huge, -math.huge, -math.huge
                for _, d in ipairs(hubGuiCache:GetDescendants()) do
                    if d:IsA("GuiObject") and d.Visible then
                        local ap, asz = d.AbsolutePosition, d.AbsoluteSize
                        if asz.X > 1 and asz.Y > 1 then
                            x1 = math.min(x1, ap.X); y1 = math.min(y1, ap.Y)
                            x2 = math.max(x2, ap.X + asz.X); y2 = math.max(y2, ap.Y + asz.Y)
                        end
                    end
                end
                if x1 < x2 then hubBlockRect = { x1 - 12, y1 - 12, x2 + 12, y2 + 12 } end
            end
        end
        local r = hubBlockRect
        return r ~= nil and x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4]
    end

    local function pointBlockedByGui(x, y)
        if insideHubWindow(x, y) then return true end
        local ok, objs = pcall(function() return LP.PlayerGui:GetGuiObjectsAtPosition(x, y) end)
        if not ok then return true end
        if objs then
            for _, o in ipairs(objs) do
                if o:IsA("GuiButton") or o:IsA("TextBox") or o:IsA("ScrollingFrame") or o.Active then return true end
            end
        end
        return false
    end

    local function findSafeClickPoint()
        local vp = Camera.ViewportSize
        local W, H = vp.X, vp.Y
        if W < 200 or H < 200 then return nil end
        local top, bottom, side = 110, 140, 30
        local stepX = math.max(24, (W - side * 2) / 22)
        local stepY = math.max(24, (H - top - bottom) / 12)
        local cands = {}
        local y = top
        while y <= H - bottom do
            local x = side
            while x <= W - side do
                local score = math.min(x - side, W - side - x) + math.min(y - top, H - bottom - y) * 0.7
                table.insert(cands, { x = math.floor(x), y = math.floor(y), score = score })
                x += stepX
            end
            y += stepY
        end
        table.sort(cands, function(a, b) return a.score < b.score end)
        for _, p in ipairs(cands) do
            if not pointBlockedByGui(p.x, p.y) then return p.x, p.y end
        end
        return nil
    end

    local lastClickAt = 0
    local function safeClick()
        if type(mousemoveabs) ~= "function" or type(mouse1click) ~= "function" then return false end
        local now = os.clock()
        if now - lastClickAt < 0.25 then return false end
        local sx, sy = findSafeClickPoint()
        if not sx then return false end
        local old = UIS:GetMouseLocation()
        local ox, oy = old.X, old.Y
        if not pcall(function() mousemoveabs(sx, sy) end) then return false end
        task.wait(0.06)
        local cur = UIS:GetMouseLocation()
        local offX, offY = cur.X - sx, cur.Y - sy
        if math.abs(offX) > 3 or math.abs(offY) > 3 then
            if math.abs(offX) > 160 or math.abs(offY) > 160 then
                pcall(function() mousemoveabs(ox, oy) end)
                return false
            end
            pcall(function() mousemoveabs(sx - offX, sy - offY) end)
            task.wait(0.06)
            cur = UIS:GetMouseLocation()
            if math.abs(cur.X - sx) > 4 or math.abs(cur.Y - sy) > 4 then
                pcall(function() mousemoveabs(ox, oy) end)
                return false
            end
        end
        lastClickAt = os.clock()
        local okClick = pcall(mouse1click)
        task.wait(0.05)
        pcall(function() mousemoveabs(ox - offX, oy - offY) end)
        return okClick == true
    end

    -- 툴 스크립트와 동일한 기지 내부 판정 (CameraBaseMode일 때 사용 불가 구역) ----
    local function isInsideBrick(point, brick)
        local v = brick.CFrame:PointToObjectSpace(point)
        return math.abs(v.X) <= brick.Size.X / 2 and math.abs(v.Y) <= brick.Size.Y / 2 and math.abs(v.Z) <= brick.Size.Z / 2
    end

    local function isPartCompletelyInside(part, brick)
        if not (part and brick and part:IsA("BasePart") and brick:IsA("BasePart")) then return false end
        local half = part.Size / 2
        local cf = part.CFrame
        for _, s in ipairs({
            Vector3.new(half.X, half.Y, half.Z), Vector3.new(half.X, half.Y, -half.Z),
            Vector3.new(half.X, -half.Y, half.Z), Vector3.new(half.X, -half.Y, -half.Z),
            Vector3.new(-half.X, half.Y, half.Z), Vector3.new(-half.X, half.Y, -half.Z),
            Vector3.new(-half.X, -half.Y, half.Z), Vector3.new(-half.X, -half.Y, -half.Z),
        }) do
            if not isInsideBrick((cf * CFrame.new(s)).Position, brick) then return false end
        end
        return true
    end

    local state = {
        buys = 0, uses = 0,
        pendingBuy = nil, buyLockUntil = 0,
        failBuyUntil = {}, failUseUntil = {},
        useBusy = false,
        shopMsg = "OFF",
        lastBuyMsg = "대기", lastUseMsg = "OFF",
    }
    Hub.shopState = state

    local function refreshShopInfo()
        local ui = Hub._shopUI
        if not ui then return end
        statSet(ui.buyCount, state.buys)
        statSet(ui.useCount, state.uses)
        local held = { 0, 0, 0 }
        for i, it in ipairs(REQ_ITEMS) do
            if findHeldTool(it.name) then held[i] = 1 end
        end
        textSet(ui.info, table.concat({
            "상점: " .. state.shopMsg,
            "구매: " .. state.lastBuyMsg,
            "사용: " .. state.lastUseMsg,
            string.format("보유: 일반 %d · 스페셜 %d · 세미 %d", held[2], held[1], held[3]),
        }, "\n"))
    end

    local function pickRequestTool()
        local now = os.clock()
        for _, item in ipairs(REQ_ITEMS) do
            if (state.failUseUntil[item.name] or 0) <= now then
                local tool = findHeldTool(item.name)
                if tool then
                    local folder = tool:FindFirstChild("Folder")
                    local cd = folder and folder:FindFirstChild("CD")
                    if not (cd and cd.Value == true) then return item, tool end
                end
            end
        end
        return nil, nil
    end

    local function useRequest(item, tool)
        local ch, hum, hrp = getChar(), getHumanoid(), getHRP()
        if not (ch and hum and hrp) then state.lastUseMsg = "캐릭터 없음"; return end
        if hum.Health <= 0 then state.lastUseMsg = "사망 상태"; return end
        local living = workspace:FindFirstChild("Living")
        if not (living and ch.Parent == living) then state.lastUseMsg = "경기 중 아님 (웨이브 대기)"; return end
        local vf = ch:FindFirstChild("ValuesFolder")
        local downed = vf and vf:FindFirstChild("Downed")
        if not downed then state.lastUseMsg = "스폰 대기"; return end
        if downed.Value == true then state.lastUseMsg = "다운 상태"; return end
        if vf:FindFirstChild("UsingTitan") then state.lastUseMsg = "이미 타이탄 사용 중"; return end
        if workspace:FindFirstChild("CameraBaseMode") then
            local map = workspace:FindFirstChild("Map")
            local inBase = map and map:FindFirstChild("InBase")
            local anti = map and map:FindFirstChild("AntiStuck")
            if (inBase and inBase:IsA("BasePart") and isPartCompletelyInside(hrp, inBase))
                or (anti and anti:IsA("BasePart") and isPartCompletelyInside(hrp, anti)) then
                state.lastUseMsg = "기지 안에서는 사용 불가"
                return
            end
        end
        local folder = tool:FindFirstChild("Folder")
        local cd = folder and folder:FindFirstChild("CD")
        if cd and cd.Value ~= false then state.lastUseMsg = "쿨다운 대기"; return end

        if tool.Parent ~= ch then
            state.lastUseMsg = "장착 중: " .. item.ko
            pcall(function() hum:EquipTool(tool) end)
            local t0 = os.clock()
            while tool.Parent ~= ch and os.clock() - t0 < 0.8 do task.wait(0.05) end
        end
        if tool.Parent ~= ch then state.lastUseMsg = "장착 실패: " .. item.ko; return end
        if S.autoUseTitan ~= true or Hub.stopped then return end
        if tool.Parent ~= ch or hum.Health <= 0 or downed.Value == true then return end
        if cd and cd.Value ~= false then state.lastUseMsg = "쿨다운 대기"; return end

        local function waitOutcome(limit)
            local t0 = os.clock()
            while os.clock() - t0 < limit do
                task.wait(0.08)
                if tool.Parent == nil then return "consumed" end
                if cd and cd.Value == true then return "cd" end
            end
            return nil
        end

        state.lastUseMsg = "사용 시도: " .. item.ko
        local clicked = false
        if item.scripted then clicked = safeClick() end
        local outcome = nil
        if clicked then outcome = waitOutcome(0.8) end

        if not outcome and S.autoUseTitan == true and tool.Parent ~= nil then
            local remote = RS:FindFirstChild(item.remote)
            if remote and remote:IsA("RemoteEvent") then
                pcall(function() remote:FireServer() end)
                local note = item.scripted and (clicked and " (클릭 무응답→직접)" or " (클릭 불가→직접)") or " (직접)"
                state.lastUseMsg = "요청 전송: " .. item.ko .. note
                outcome = waitOutcome(1.0)
            end
        end

        if outcome then
            state.uses += 1
            if outcome == "consumed" then
                state.lastUseMsg = "사용 완료: " .. item.ko
            else
                state.lastUseMsg = "사용됨(쿨다운): " .. item.ko
            end
        else
            state.failUseUntil[item.name] = os.clock() + 4
            state.lastUseMsg = "무반응: " .. item.ko .. " (잠시 후 재시도)"
        end
    end

    task.spawn(function()
        while not Hub.stopped do
            local ok, err = pcall(function()
                local now = os.clock()

                -- 1) 직전 구매 요청 결과 확인
                if state.pendingBuy then
                    local pb = state.pendingBuy
                    if findHeldTool(pb.item.name) then
                        state.pendingBuy = nil
                        state.buys += 1
                        state.buyLockUntil = now + 1.2
                        state.lastBuyMsg = string.format("구매 완료: %s (-%d C)", pb.item.ko, math.floor(pb.price or 0))
                    elseif now - pb.at > 2.8 then
                        state.pendingBuy = nil
                        state.failBuyUntil[pb.item.name] = now + 4
                        state.lastBuyMsg = "구매 실패(서버 거절/잔액/조건): " .. pb.item.ko
                    else
                        state.lastBuyMsg = "구매 확인 중: " .. pb.item.ko
                    end
                end

                -- 2) 상점 자동 구매
                local sg = getShopGui()
                local wantBuy = S.shopAutoBuy == true
                local canShop = workspace:FindFirstChild("CanUseShop")
                local canShopOn = canShop and canShop.Value == true
                if S.shopAutoBuy ~= true then
                    Hub.shopTraveling = false
                    state.shopMsg = "OFF"
                elseif not sg then
                    Hub.shopTraveling = false
                    state.shopMsg = "상점 GUI 없음 (003-A)"
                elseif sg.Enabled ~= true then
                    if canShopOn and wantBuy then
                        local moved, msg = shopMoveToHeli()
                        state.shopMsg = msg or "상점 범위 밖"
                    elseif canShopOn then
                        Hub.shopTraveling = false
                        state.shopMsg = "상점 GUI 닫힘"
                    else
                        Hub.shopTraveling = false
                        state.shopMsg = "헬기 상점 대기 중 (미도착/CanUseShop OFF)"
                    end
                else
                    Hub.shopTraveling = false
                    local enabled = {}
                    for _, item in ipairs(REQ_ITEMS) do
                        if S[item.flag] == true then table.insert(enabled, item) end
                    end
                    if #enabled == 0 then
                        state.shopMsg = "이용 가능 · 구매할 항목 선택 안 됨"
                    else
                        local bestItem, bestPrice, firstBlock = nil, nil, nil
                        local heldLabels = {}
                        for _, item in ipairs(enabled) do
                            if findHeldTool(item.name) then
                                table.insert(heldLabels, item.label)
                            elseif (state.failBuyUntil[item.name] or 0) > now then
                                firstBlock = firstBlock or (item.label .. " 재시도 대기")
                            else
                                local frame, why = getShopFrame(sg, item.name)
                                local block = why
                                local price = nil
                                if frame then
                                    local lock = frame:GetAttribute("LockedUntilWave")
                                    if lock ~= nil then
                                        block = string.format("%s 웨이브 %s 잠금", item.label, tostring(lock))
                                    else
                                        price = priceOf(item.name, frame)
                                        local money = moneyNow()
                                        if not price then
                                            block = item.label .. " 가격 확인 불가"
                                        elseif not money then
                                            block = "돈 정보 없음"
                                        elseif money < price then
                                            block = string.format("%s 돈 부족 (%d/%d C)", item.label, math.floor(money), math.floor(price))
                                        end
                                    end
                                end
                                if block then
                                    firstBlock = firstBlock or block
                                elseif not bestItem then
                                    bestItem, bestPrice = item, price
                                end
                            end
                        end

                        state.shopMsg = "이용 가능" .. (bestItem and (" · 다음: " .. bestItem.label) or "")
                        if state.pendingBuy then
                            -- 결과 확인 중 (lastBuyMsg 유지)
                        elseif now < state.buyLockUntil then
                            state.lastBuyMsg = "구매 쿨다운 대기"
                        elseif bestItem then
                            local remote = RS:FindFirstChild("ShopSystem")
                            if remote and remote:IsA("RemoteEvent") then
                                local okf, ferr = pcall(function() remote:FireServer("Buy", bestItem.name) end)
                                if okf then
                                    state.pendingBuy = { item = bestItem, at = now, price = bestPrice }
                                    state.lastBuyMsg = string.format("구매 요청: %s (%d C)", bestItem.ko, math.floor(bestPrice))
                                else
                                    state.buyLockUntil = now + 2
                                    state.lastBuyMsg = "구매 전송 오류: " .. tostring(ferr)
                                end
                            else
                                state.buyLockUntil = now + 2
                                state.lastBuyMsg = "ShopSystem 리모트 없음"
                            end
                        elseif #heldLabels > 0 and #heldLabels == #enabled then
                            state.lastBuyMsg = "이미 보유 중: " .. table.concat(heldLabels, ", ")
                        elseif firstBlock then
                            state.lastBuyMsg = firstBlock
                        else
                            state.lastBuyMsg = "구매 대기"
                        end
                    end
                end

                -- 3) 요청 아이템 자동 사용
                if S.autoUseTitan ~= true then
                    state.lastUseMsg = "OFF"
                elseif state.useBusy then
                    -- 사용 처리 중 (워커가 메시지 갱신)
                elseif state.pendingBuy then
                    -- 구매 확인 끝나고 사용
                else
                    local item, tool = pickRequestTool()
                    if item and tool then
                        state.useBusy = true
                        task.spawn(function()
                            local okU, errU = pcall(useRequest, item, tool)
                            if not okU then state.lastUseMsg = "사용 오류: " .. tostring(errU) end
                            state.useBusy = false
                        end)
                    else
                        local anyHeld, anyCd = false, false
                        for _, it in ipairs(REQ_ITEMS) do
                            local t = findHeldTool(it.name)
                            if t then
                                anyHeld = true
                                local f = t:FindFirstChild("Folder")
                                local c = f and f:FindFirstChild("CD")
                                if c and c.Value == true then anyCd = true end
                            end
                        end
                        local anyBackoff = false
                        for _, it in ipairs(REQ_ITEMS) do
                            if (state.failUseUntil[it.name] or 0) > os.clock() then anyBackoff = true end
                        end
                        if not anyHeld then
                            state.lastUseMsg = "보유한 타이탄 요청 아이템 없음"
                        elseif anyCd then
                            state.lastUseMsg = "쿨다운 대기"
                        elseif anyBackoff and not string.find(state.lastUseMsg, "무반응", 1, true) then
                            state.lastUseMsg = "재시도 대기"
                        elseif not anyBackoff then
                            state.lastUseMsg = "대기"
                        end
                    end
                end
            end)
            if not ok then state.shopMsg = "오류: " .. tostring(err) end
            pcall(refreshShopInfo)
            task.wait(0.35)
        end
    end)
end

local SKILL_KEYS = { "Q", "E", "R", "T", "Y", "F", "G", "H", "Z", "X", "C", "V", "B" }
local farmState = { target = nil, tween = nil, lastClick = 0, hasTarget = false }
local holdoutState = {
    phase = "idle", moving = false, waypoint = 1, rounds = 0, tokens = 0,
    lastToken = nil, protect = false, platform = nil, hum = nil, humConn = nil, resultText = "",
}
Hub.farmState = farmState
Hub.holdoutState = holdoutState

local function sendKey(name)
    local kc = Enum.KeyCode[name]
    if not kc then return end
    pcall(function() VIM:SendKeyEvent(true, kc, false, game) end)
    task.wait(0.05)
    pcall(function() VIM:SendKeyEvent(false, kc, false, game) end)
end

-- 자동 사냥 타깃 선택: 아군 이중 필터링
task.spawn(function()
    while not Hub.stopped do
        local hrp = getHRP()
        if feature("autoFarm") and hrp and not holdoutState.moving and not Hub.shopTraveling and not Hub.shopWindow then
            local origin = hrp.Position
            local best, bestDist = nil, math.huge
            for _, t in ipairs(Hub.targets) do
                if t.model and t.model.Parent and t.hum and t.hum.Health > 0 and isEnemyModel(t.model) then
                    local d = (t.root.Position - origin).Magnitude
                    if d < bestDist then best, bestDist = t, d end
                end
            end
            farmState.hasTarget = best ~= nil
            if best then
                farmState.goalPos = best.root.Position
                if (S.farmMode or "tween") == "teleport" then
                    local tpos = best.root.Position
                    local dir = Vector3.new(origin.X - tpos.X, 0, origin.Z - tpos.Z)
                    if dir.Magnitude < 0.05 then dir = Vector3.new(1, 0, 0) end
                    local dest = Vector3.new((tpos + dir.Unit * 4.5).X, tpos.Y, (tpos + dir.Unit * 4.5).Z)
                    if not S.fly then
                        hrp.CFrame = CFrame.lookAt(dest, tpos)
                        hrp.AssemblyLinearVelocity = Vector3.zero
                    end
                    farmState.tpTarget = best.model
                else
                    farmState.tpTarget = nil
                end
                farmState.target = best.model
                if bestDist <= 30 then
                    local tpos = best.root.Position
                    if not S.fly then
                        local cur = hrp.Position
                        if (tpos - cur).Magnitude > 0.1 then hrp.CFrame = CFrame.lookAt(cur, tpos) end
                    end
                end
                -- 적 인식되면 평타 신호 계속 전송 (거리 조건 완화)
                if tick() - farmState.lastClick > 0.08 then
                    farmState.lastClick = tick()
                    doM1()
                end
            else
                farmState.target = nil; farmState.goalPos = nil; farmState.tpTarget = nil
            end
        else
            farmState.hasTarget = false; farmState.goalPos = nil; farmState.tpTarget = nil
        end
        task.wait(0.1)
    end
end)

track(RunService.RenderStepped:Connect(function(dt)
    if Hub.stopped or not feature("autoFarm") or Hub.shopTraveling or Hub.shopWindow or S.fly or (S.farmMode or "tween") ~= "tween" then return end
    local goal, hrp = farmState.goalPos, getHRP()
    if not (goal and hrp) then return end
    local pos = hrp.Position
    local delta = goal - pos
    local dist = delta.Magnitude
    local stopDist = 4.5
    if dist <= stopDist then
        if dist > 0.1 then hrp.CFrame = CFrame.lookAt(pos, goal) end
        hrp.AssemblyLinearVelocity = Vector3.zero
        return
    end
    local speed = math.max(20, S.farmSpeed or 100)
    local step = math.min(speed * dt, dist - stopDist)
    hrp.CFrame = CFrame.lookAt(pos + delta.Unit * step, goal)
    hrp.AssemblyLinearVelocity = Vector3.zero
end))

task.spawn(function()
    while not Hub.stopped do
        local use = feature("autoSkills")
        if use and S.syncSkills then use = feature("autoFarm") and farmState.hasTarget == true end
        if use then
            local key = S.skillKey or "ALL"
            if key == "ALL" then
                for _, k in ipairs(SKILL_KEYS) do
                    if Hub.stopped or not feature("autoSkills") then break end
                    if S.syncSkills and not (feature("autoFarm") and farmState.hasTarget) then break end
                    sendKey(k); task.wait(0.08)
                end
                task.wait(0.2)
            else
                sendKey(key); task.wait(0.12)
            end
        else
            task.wait(0.1)
        end
    end
end)

-- 홀드아웃 자동 파밍 -----------------------------------------------------
local HOLDOUT_MODE = "AstroV2"
local HOLDOUT_POINTS = {
    Vector3.new(-667.04, 294.55, -541.59), Vector3.new(490.13, 297.22, -541.59),
    Vector3.new(447.9, 297.11, 487.81), Vector3.new(-666.23, 297.03, 487.7),
}
local HOLDOUT_CENTER = Vector3.new(-30.87, 2.07, -14.92)
local HOLDOUT_FINAL_TRIGGER, HOLDOUT_FLY_SPEED = 12, 400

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
    if holdoutState.platform then pcall(function() holdoutState.platform:Destroy() end); holdoutState.platform = nil end
end

local function holdoutGetPlatform()
    local p = holdoutState.platform
    if p and p.Parent then return p end
    p = Instance.new("Part"); p.Name = "BBS_HoldoutPlatform"; p.Size = Vector3.new(8, 1, 8)
    p.Transparency = 1; p.Anchored = true; p.CanCollide = true; p.CanQuery = false; p.CanTouch = false; p.CastShadow = false
    p.Parent = workspace; holdoutState.platform = p
    return p
end

local function holdoutAttachHumanoid(hum)
    if holdoutState.hum == hum then return end
    if holdoutState.humConn then pcall(function() holdoutState.humConn:Disconnect() end) end
    holdoutState.hum = hum
    holdoutState.humConn = hum.HealthChanged:Connect(function(h)
        if not holdoutState.protect or S.holdoutFarm ~= true then return end
        if hum.Parent and h > 0 and hum.Health > 0 and hum.MaxHealth > 0 and hum.Health < hum.MaxHealth then
            hum.Health = hum.MaxHealth
        end
    end)
end

track(RunService.RenderStepped:Connect(function(dt)
    if Hub.stopped then return end
    if S.holdoutFarm ~= true then
        Hub.shopWindow = false
        if holdoutState.moving or holdoutState.platform or holdoutState.phase ~= "idle" or holdoutState.protect then
            holdoutState.phase = "idle"; holdoutState.moving = false; holdoutState.protect = false; holdoutDestroyPlatform()
        end
        return
    end
    local modeInst, waveInst, timerInst = workspace:FindFirstChild("Mode"), workspace:FindFirstChild("Wave"), workspace:FindFirstChild("TimerWave")
    local modeVal = modeInst and modeInst.Value or nil
    local waveVal = waveInst and tonumber(waveInst.Value) or 0
    local timerVal = timerInst and tonumber(timerInst.Value) or 0
    if not (modeVal == HOLDOUT_MODE and waveVal >= 1) then
        Hub.shopWindow = false
        if holdoutState.phase ~= "idle" or holdoutState.moving or holdoutState.platform then
            holdoutState.phase = "idle"; holdoutState.moving = false; holdoutState.protect = false; holdoutDestroyPlatform()
        end
        return
    end
    local mrGui = LP.PlayerGui:FindFirstChild("ModeResult")
    if mrGui and mrGui.Enabled then
        Hub.shopWindow = false
        holdoutState.phase = "result"; holdoutState.moving = false; holdoutState.protect = false; holdoutDestroyPlatform(); return
    end
    if holdoutState.phase == "result" then
        if timerVal > 60 then holdoutState.phase = "loop"; holdoutState.waypoint = 1
        else Hub.shopWindow = false; holdoutState.moving = false; holdoutState.protect = false; holdoutDestroyPlatform(); return end
    end
    if holdoutState.phase == "idle" then holdoutState.phase = "loop"; holdoutState.waypoint = 1 end

    -- 웨이브 사이 헬기 상점 창: 자동 구매 중이면 홀드아웃 비행을 멈추고 상점으로 이동하게 둔다
    if S.shopAutoBuy == true then
        local cusInst = workspace:FindFirstChild("CanUseShop")
        local sgGui = LP.PlayerGui:FindFirstChild("003-A")
        if (cusInst and cusInst.Value == true) or (sgGui and sgGui.Enabled == true) then
            Hub.shopWindow = true
            holdoutState.moving = false
            holdoutState.protect = true
            holdoutDestroyPlatform()
            return
        end
    end
    Hub.shopWindow = false

    if timerVal <= HOLDOUT_FINAL_TRIGGER then holdoutState.phase = "center"
    elseif holdoutState.phase == "center" and timerVal > HOLDOUT_FINAL_TRIGGER + 5 then holdoutState.phase = "loop"; holdoutState.waypoint = 1 end

    local ch = getChar()
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
    if not (ch and hum and hrp) or hum.Health <= 0 then holdoutState.moving = false; holdoutState.protect = true; return end

    holdoutAttachHumanoid(hum); holdoutState.protect = true
    if hum.Health < hum.MaxHealth then hum.Health = hum.MaxHealth end

    local plat, cur = holdoutGetPlatform(), hrp.Position
    local target, lock = nil, false
    if holdoutState.phase == "center" then
        target = HOLDOUT_CENTER; if (cur - target).Magnitude <= 2 then lock = true end
    else
        local wp = HOLDOUT_POINTS[holdoutState.waypoint] or HOLDOUT_POINTS[1]
        if (cur - wp).Magnitude <= 8 then holdoutState.waypoint = (holdoutState.waypoint % #HOLDOUT_POINTS) + 1; wp = HOLDOUT_POINTS[holdoutState.waypoint] end
        target = wp
    end
    local nextPos = lock and target or (cur + ((target - cur).Magnitude > 0.001 and (target - cur).Unit * math.min(math.max(0, HOLDOUT_FLY_SPEED * dt), (target - cur).Magnitude) or Vector3.zero))
    plat.CFrame = CFrame.new(nextPos - Vector3.new(0, 3.5, 0))
    hrp.CFrame = CFrame.new(nextPos); hrp.AssemblyLinearVelocity = Vector3.zero; holdoutState.moving = true
end))

local modeResultRemote = RS:FindFirstChild("ModeResult")
if modeResultRemote then
    track(modeResultRemote.OnClientEvent:Connect(function(payload)
        if type(payload) ~= "table" or payload.Kind ~= "Show" or payload.Mode ~= HOLDOUT_MODE or S.holdoutFarm ~= true then return end
        holdoutState.phase = "result"; holdoutState.moving = false; holdoutState.protect = false; holdoutDestroyPlatform(); holdoutState.rounds += 1
        local you = type(payload.You) == "table" and payload.You or nil
        local rewards = {}
        if you and type(you.Items) == "table" then
            for _, it in ipairs(you.Items) do
                if type(it) == "table" and it.Name then rewards[#rewards+1] = string.format("%s x%s", tostring(it.Name), tostring(it.Amount or 1)) end
            end
        end
        holdoutState.resultText = string.format("최근 결과: %s%s · 보상: %s", tostring(payload.Outcome or "?"), you and (you.Survived and " · 생존" or " · 사망") or "", #rewards > 0 and table.concat(rewards, ", ") or "없음")
        task.spawn(function()
            task.wait(1.2)
            if S.holdoutFarm == true and modeResultRemote.Parent then pcall(function() modeResultRemote:FireServer("Ready") end) end
        end)
    end))
end

task.spawn(function()
    local phaseKo = { idle = "대기", loop = "회피 비행", center = "중앙 초록 원 대기", result = "결과 확인" }
    while not Hub.stopped do
        local tok = getAstroTokens()
        if tok ~= nil then
            if holdoutState.lastToken == nil then holdoutState.lastToken = tok
            elseif tok > holdoutState.lastToken then
                if S.holdoutFarm == true then holdoutState.tokens += (tok - holdoutState.lastToken) end
                holdoutState.lastToken = tok
            elseif tok < holdoutState.lastToken then holdoutState.lastToken = tok end
        end
        local timerInst = workspace:FindFirstChild("TimerWave")
        local modeInst = workspace:FindFirstChild("Mode")
        local waveInst = workspace:FindFirstChild("Wave")
        local timerVal = timerInst and tonumber(timerInst.Value) or 0
        statSet(statHoldoutRounds, holdoutState.rounds)
        statSet(statHoldoutTokens, holdoutState.tokens)
        statSet(statHoldoutTimer, math.max(0, math.floor(timerVal)))

        local status = "OFF"
        if S.holdoutFarm == true then
            status = string.format("%s · 모드 %s · W%s · T%s", phaseKo[holdoutState.phase] or holdoutState.phase, tostring(modeInst and modeInst.Value or "?"), tostring(waveInst and waveInst.Value or "?"), tostring(math.floor(timerVal)))
            if holdoutState.resultText ~= "" then status = status .. "\n" .. holdoutState.resultText end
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
        local frame = waves and waves:FindFirstChild("Frame")
        if frame then
            for name, statObj in pairs({ ["TextLabel"] = statAct, ["Toilet left"] = statToilet, ["Timer"] = statTimer }) do
                local lbl = frame:FindFirstChild(name)
                local n = lbl and tonumber((lbl.Text:gsub("%D", "")))
                if n then statSet(statObj, n) end
            end
        end

        frames += 1
        if tick() - fpsTime >= 1 then statSet(statFps, math.floor(frames / (tick() - fpsTime))); frames, fpsTime = 0, tick() end

        pcall(function()
            local ping = StatsService.Network.ServerStatsItem["Data Ping"]
            local v = ping and ping:GetValue()
            if type(v) == "number" then statSet(statPing, math.floor(v)) end
        end)
        task.wait(0.5)
    end
end)

Hub._ui = {
    statQuestDaily = statQuestDaily, statQuestClaim = statQuestClaim, statQuestHours = statQuestHours,
    statQuestEndless = statQuestEndless, questInfoText = questInfoText, statMoney = statMoney, statFps = statFps,
}

function Hub.stop()
    Hub.stopped = true
    pcall(function() RunService:UnbindFromRenderStep("BBS_MOVE_LOCK") end)
    disconnectMoveLockSignals()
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
    if holdoutState.humConn then pcall(function() holdoutState.humConn:Disconnect() end); holdoutState.humConn = nil end
    holdoutState.protect = false; holdoutState.moving = false; holdoutDestroyPlatform()
    stopFly()
    pcall(function() window:Unload() end)
    getgenv().__BBS_HUB = nil
end

window:Notify({ title = "BBS Hub 로드 완료", content = "RightShift 로 메뉴 열기/닫기" })
