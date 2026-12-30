-- ZEZ Blox Fruits Script (Full Features + Light String Encoding + Co-Admin Panel + Cloudflare Worker + AUTO FARM)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")

-- فك تشفير خفيف للنصوص الحساسة (متوافق مع Delta)
local function decodeBytes(tbl)
	local out = table.create(#tbl)
	for i = 1, #tbl do
		out[i] = string.char(tbl[i])
	end
	return table.concat(out)
end

local function s(bytes)
	local ok, res = pcall(decodeBytes, bytes)
	return ok and res or ""
end

local ADMIN_NAME = s({77,111,104,97,109,101,100,95,55,55,55,55,50,50}) -- Mohamed_777722
local DEFAULT_PASSWORD = s({75,73,78,71}) -- KING
local API_BASE = s({104,116,116,112,115,58,47,47,122,101,122,45,97,117,116,104,45,97,112,105,46,97,104,109,101,100,102,97,119,113,121,54,51,46,119,111,114,107,101,114,115,46,100,101,118})
local ADMIN_TOKEN = s({90,69,90,95,65,100,109,105,110,95,57,57,56,49}) -- ZEZ_Admin_9981

local INITIAL_CO_ADMINS = {
	[s({65,104,109,101,100,50,51,53,107,49,50,51})] = true, -- Ahmed235k123
	[s({69,108,115,104,97,98,97,104,95,50,51})] = true, -- Elshabah_23
}

local SESSION_FILE = "ZEZ_AuthSession.json"
local CO_ADMIN_FILE = "ZEZ_CoAdmins.json"

local player = Players.LocalPlayer
local isAdmin = (player.Name == ADMIN_NAME)
local camera = Workspace.CurrentCamera

local vim = nil
pcall(function() vim = game:GetService("VirtualInputManager") end)

local MAX_BOAT_SPEED, ICON_SIZE = 600, 44
local scriptUnloaded, connections = false, {}
local function trackConn(c) connections[#connections + 1] = c; return c end

local function readJsonFile(path)
	if type(isfile) == "function" and type(readfile) == "function" then
		local ok, exists = pcall(isfile, path)
		if ok and exists then
			local rok, raw = pcall(readfile, path)
			if rok and type(raw) == "string" and #raw > 0 then
				local dok, decoded = pcall(function() return HttpService:JSONDecode(raw) end)
				if dok and type(decoded) == "table" then return decoded end
			end
		end
	end
	return nil
end

local function writeJsonFile(path, data)
	if type(writefile) == "function" then
		local ok, encoded = pcall(function() return HttpService:JSONEncode(data) end)
		if ok then pcall(writefile, path, encoded) end
	end
end

local CO_ADMIN_NAMES = {}
for k, v in pairs(INITIAL_CO_ADMINS) do if v then CO_ADMIN_NAMES[k] = true end end
do
	local savedCo = readJsonFile(CO_ADMIN_FILE)
	if type(savedCo) == "table" then
		for k, v in pairs(savedCo) do
			if type(k) == "string" then CO_ADMIN_NAMES[k] = (v == true) end
		end
	end
end
local function saveCoAdminsLocal() writeJsonFile(CO_ADMIN_FILE, CO_ADMIN_NAMES) end

local function httpRequest(opts)
	local reqFunc = (type(request) == "function" and request)
		or (type(http_request) == "function" and http_request)
		or (syn and type(syn.request) == "function" and syn.request)
	if not reqFunc then return false, nil, "No HTTP function" end

	local ok, res = pcall(reqFunc, {
		Url = opts.Url,
		Method = opts.Method or "GET",
		Headers = opts.Headers or {},
		Body = opts.Body,
	})
	if not ok or type(res) ~= "table" then return false, nil, tostring(res) end

	local code = tonumber(res.StatusCode) or 0
	if code < 200 or code >= 300 then return false, nil, "HTTP " .. tostring(code) end

	local decoded = nil
	if type(res.Body) == "string" and #res.Body > 0 then
		local dok, parsed = pcall(function() return HttpService:JSONDecode(res.Body) end)
		decoded = dok and parsed or res.Body
	end
	return true, decoded, nil
end

local function apiCheckBanned(uid)
	local ok, data = httpRequest({ Url = string.format("%s/check?userId=%s", API_BASE, tostring(uid)), Method = "GET" })
	if ok and type(data) == "table" then return data.banned == true, data.reason end
	return false, nil
end

local function apiRecordUser(uid, name)
	pcall(function()
		httpRequest({
			Url = API_BASE .. "/register",
			Method = "POST",
			Headers = { ["Content-Type"] = "application/json" },
			Body = HttpService:JSONEncode({ userId = uid, name = name, lastSeen = os.date("!%Y-%m-%dT%H:%M:%SZ") }),
		})
	end)
end

local function apiFetchUsers()
	local ok, data, err = httpRequest({
		Url = API_BASE .. "/users",
		Method = "GET",
		Headers = { ["Authorization"] = "Bearer " .. ADMIN_TOKEN },
	})
	if ok and type(data) == "table" and type(data.users) == "table" then return true, data.users, nil end
	return false, {}, err or "Failed to load users"
end

local function apiSetBan(uid, shouldBan, reason)
	local endpoint = shouldBan and "/ban" or "/unban"
	local ok, _, err = httpRequest({
		Url = API_BASE .. endpoint,
		Method = "POST",
		Headers = { ["Content-Type"] = "application/json", ["Authorization"] = "Bearer " .. ADMIN_TOKEN },
		Body = HttpService:JSONEncode({ userId = tostring(uid), reason = reason or "Banned by admin" }),
	})
	return ok, err
end

local function apiSetCoAdmin(uid, name, shouldBeCoAdmin)
	local endpoint = shouldBeCoAdmin and "/coadmin" or "/uncoadmin"
	local ok, _, err = httpRequest({
		Url = API_BASE .. endpoint,
		Method = "POST",
		Headers = { ["Content-Type"] = "application/json", ["Authorization"] = "Bearer " .. ADMIN_TOKEN },
		Body = HttpService:JSONEncode({ userId = tostring(uid), name = tostring(name), coAdmin = shouldBeCoAdmin == true }),
	})
	return ok, err
end

local hasBypass = isAdmin or (CO_ADMIN_NAMES[player.Name] == true)
local currentPasswordLower = string.lower(DEFAULT_PASSWORD)
local savedSession = readJsonFile(SESSION_FILE)
local hasValidSavedSession = (
	type(savedSession) == "table"
	and savedSession.userId == player.UserId
	and type(savedSession.password) == "string"
	and string.lower(savedSession.password) == currentPasswordLower
)

local state = {
	fastAttack = false, autoProximity = true, multiTarget = true, autoFace = false,
	walkOnWater = true, boatSpeedEnabled = false, boatSpeed = 120, AntiLagUsed = false,
	attackDelay = 0.06, attackRange = 75, maxTargets = 12, activeTab = "PVP",
	silentAim = true, camAimbot = false, pvpTeamCheck = false, espPlayers = false,
	pvpMaxDist = 250, pvpSmoothness = 0.25, pvpTargetPart = "Head"
}

local farmState = {
	autoFarmLevel = false,
	autoFarmRaid = false,
	autoFarmEvent = false,
	autoFarmBoss = false,
	autoFarmHunter = false,
	selectedBoss = "Auto",
	farmHeight = 12,
	botDistance = 22,
	raidWaitHeight = 55,
	raidHopCooldown = 2.0,
	raidAttackRange = 280,
	farmSpeed = 260,
	attackDelay = 0.14,
	attackRange = 125,
	multiTarget = true,
	maxTargets = 24,
	sameSpotRadius = 45,
	respectManualTool = true,
}

local lastAttack, lastFarmAttack, lastPvpScan, lastBoatScan, lastEspScan, lastBanCheck = 0, 0, 0, 0, 0, 0
local targetIndex, currentPvpTarget, cachedBoatSeat = 0, nil, nil
local isLoggedIn, isBannedLocked = false, false

-- متغيرات AUTO FARM
local CASTLE_POS = Vector3.new(-5075, 314, -3156)
local CASTLE_RADIUS = 1200
local FACTORY_POS = Vector3.new(448, 199, -441)
local FACTORY_RADIUS = 450

local flightGoal = nil
local lastRaidHop = 0
local lastHunterQuestReq = 0
local hunterQuestTaken = false
local currentSea = "Sea3"
local activeQuestMob = nil
local manualEquipUntil = 0
local savedCollision = {}
local clearedIslandCenters = {}
local visitedRaidIslands = {}
local lockedRaidGoal = nil
local lockedRaidKey = nil
local flightBV = nil
local flightBG = nil
local noEnemyTicks = 0
local statusLockUntil = 0
local bossList = { "Auto" }
local dropdownOpen = false
local bossEngaged = false
local hunterEngaged = false
local eventEngaged = false

local BOSS_BY_SEA = {
	Sea1 = {
		"Gorilla King", "Bobby", "The Saw", "Vice Admiral", "Saber Expert",
		"Warden", "Chief Warden", "Swan", "Magma Admiral", "Fishman Lord",
		"Wysper", "Thunder God", "Cyborg",
	},
	Sea2 = {
		"Diamond", "Jeremy", "Fajita", "Smoke Admiral",
		"Awakened Ice Admiral", "Tide Keeper", "Don Swan",
	},
	Sea3 = {
		"Stone", "Island Empress", "Kilo Admiral", "Captain Elephant",
		"Beautiful Pirate", "Cake Queen", "rip_indra True Form",
		"Dough King", "Soul Reaper", "Longma", "Cake Prince",
	},
}

local QUEST_SEA1 = {
	{ id = "BanditQuest1",  tier = 1, level = 1,   mob = "Bandit" },
	{ id = "JungleQuest",   tier = 1, level = 10,  mob = "Monkey" },
	{ id = "JungleQuest",   tier = 2, level = 15,  mob = "Gorilla" },
	{ id = "BuggyQuest1",   tier = 1, level = 30,  mob = "Pirate" },
	{ id = "DesertQuest",   tier = 1, level = 60,  mob = "Desert Bandit" },
	{ id = "SnowQuest",     tier = 1, level = 90,  mob = "Snow Bandit" },
	{ id = "MarineQuest2",  tier = 1, level = 120, mob = "Chief Petty Officer" },
	{ id = "SkyQuest",      tier = 1, level = 150, mob = "Sky Bandit" },
	{ id = "PrisonerQuest", tier = 1, level = 190, mob = "Prisoner" },
	{ id = "ColosseumQuest",tier = 1, level = 250, mob = "Toga Warrior" },
	{ id = "MagmaQuest",    tier = 1, level = 300, mob = "Military Soldier" },
	{ id = "FishmanQuest",  tier = 1, level = 375, mob = "Fishman Warrior" },
	{ id = "SkyExp1Quest",  tier = 1, level = 450, mob = "God's Guard" },
	{ id = "SkyExp2Quest",  tier = 1, level = 525, mob = "Royal Squad" },
	{ id = "FountainQuest", tier = 1, level = 625, mob = "Galley Pirate" },
}

local QUEST_SEA2 = {
	{ id = "Area1Quest",        tier = 1, level = 700,  mob = "Raider" },
	{ id = "Area2Quest",        tier = 1, level = 775,  mob = "Swan Pirate" },
	{ id = "MarineQuest3",      tier = 1, level = 875,  mob = "Marine Lieutenant" },
	{ id = "ZombieQuest",       tier = 1, level = 950,  mob = "Zombie" },
	{ id = "SnowMountainQuest", tier = 1, level = 1000, mob = "Snow Trooper" },
	{ id = "IceSideQuest",      tier = 1, level = 1100, mob = "Lab Subordinate" },
	{ id = "FireSideQuest",     tier = 1, level = 1175, mob = "Magma Ninja" },
	{ id = "ShipQuest1",        tier = 1, level = 1250, mob = "Ship Deckhand" },
	{ id = "FrostQuest",        tier = 1, level = 1350, mob = "Arctic Warrior" },
	{ id = "ForgottenQuest",    tier = 1, level = 1425, mob = "Sea Soldier" },
}

local QUEST_SEA3 = {
	{ id = "PiratePortQuest",     tier = 1, level = 1500, mob = "Pirate Millionaire" },
	{ id = "DragonCrewQuest",     tier = 1, level = 1575, mob = "Dragon Crew Warrior" },
	{ id = "VenomCrewQuest",      tier = 4, level = 1700, mob = "Marine Commodore" },
	{ id = "HauntedQuest1",       tier = 1, level = 1975, mob = "Reborn Skeleton" },
	{ id = "NutsIslandQuest",     tier = 1, level = 2075, mob = "Peanut Scout" },
	{ id = "IceCreamIslandQuest", tier = 1, level = 2125, mob = "Ice Cream Chef" },
	{ id = "CakeQuest2",          tier = 1, level = 2250, mob = "Baking Staff" },
	{ id = "ChocQuest1",          tier = 1, level = 2300, mob = "Cocoa Warrior" },
	{ id = "CandyQuest1",         tier = 1, level = 2400, mob = "Candy Pirate" },
	{ id = "TikiQuest1",          tier = 1, level = 2450, mob = "Isle Outlaw" },
	{ id = "SubmergedQuest1",     tier = 1, level = 2600, mob = "Reef Bandit" },
}

local MOB_SPAWNS = {
	["Bandit"] = Vector3.new(-1193.9, 12, -549.8),
	["Monkey"] = Vector3.new(-1866.3, 29.9, 21.6),
	["Gorilla"] = Vector3.new(-1266.6, 14.5, -462.0),
	["Pirate"] = Vector3.new(-981.0, 30.4, 3966.8),
	["Desert Bandit"] = Vector3.new(999.9, 7.6, 4490.3),
	["Snow Bandit"] = Vector3.new(1519.5, 78.0, -1510.9),
	["Chief Petty Officer"] = Vector3.new(-4763.7, 13.4, 4288.8),
	["Sky Bandit"] = Vector3.new(-4973.7, 280.7, -1119.4),
	["Prisoner"] = Vector3.new(5278.6, 7.1, 391.6),
	["Toga Warrior"] = Vector3.new(-1973.1, 9.0, -2744.9),
	["Military Soldier"] = Vector3.new(-5623.8, 17.0, 8314.1),
	["Fishman Warrior"] = Vector3.new(60736.8, 23.8, 1396.3),
	["God's Guard"] = Vector3.new(-4082.9, 1087.3, -414.1),
	["Royal Squad"] = Vector3.new(-6706.9, 5551.4, 1155.4),
	["Galley Pirate"] = Vector3.new(5430.4, 78.0, 3953.6),
	["Raider"] = Vector3.new(-612.4, 40.0, 2557.4),
	["Swan Pirate"] = Vector3.new(1067.0, 72.8, 1080.9),
	["Marine Lieutenant"] = Vector3.new(-2583.9, 71.0, -3039.6),
	["Zombie"] = Vector3.new(-5615.0, 49.3, -938.5),
	["Snow Trooper"] = Vector3.new(484.3, 400.8, -5472.4),
	["Lab Subordinate"] = Vector3.new(-5998.3, 90.0, -4386.5),
	["Magma Ninja"] = Vector3.new(-5711.4, 47.4, -5658.5),
	["Ship Deckhand"] = Vector3.new(1157.3, 125.6, 32930.1),
	["Arctic Warrior"] = Vector3.new(6271.3, 27.6, -6151.5),
	["Sea Soldier"] = Vector3.new(-2550.9, 28.5, -9840.0),
	["Pirate Millionaire"] = Vector3.new(-232.9, 57.0, 5757.8),
	["Dragon Crew Warrior"] = Vector3.new(7217.8, 56.6, -680.8),
	["Marine Commodore"] = Vector3.new(2577.3, 75.6, -7739.9),
	["Reborn Skeleton"] = Vector3.new(-8710.1, 141.0, 6112.9),
	["Peanut Scout"] = Vector3.new(-1924.0, 37.3, -10199.7),
	["Ice Cream Chef"] = Vector3.new(-502.4, 64.6, -10873.8),
	["Baking Staff"] = Vector3.new(-1774.1, 34.7, -12850.5),
	["Cocoa Warrior"] = Vector3.new(-128.7, 26.2, -12249.8),
	["Candy Pirate"] = Vector3.new(-1226.8, 36.3, -14777.6),
	["Isle Outlaw"] = Vector3.new(-16351.8, 23.5, -282.5),
	["Reef Bandit"] = Vector3.new(10899.9, -2145.2, 9279.3),
}

local FRUIT_KEYWORDS = {
	"bomb", "spike", "chop", "spring", "kil", "spin", "bird", "smoke", "flame",
	"ice", "sand", "dark", "diamond", "light", "rubber", "barrier", "magma",
	"quake", "buddha", "love", "spider", "sound", "phoenix", "portal", "rumble",
	"pain", "blizzard", "gravity", "mammoth", "trex", "dough", "shadow", "venom",
	"control", "gas", "spirit", "leopard", "kitsune", "yeti", "dragon"
}

local function isFruitTool(tool)
	if not tool or not tool:IsA("Tool") then return false end
	if tool:GetAttribute("FruitName") ~= nil or tool:GetAttribute("IsFruit") == true then return true end
	local lower = string.lower(tool.Name)
	if string.find(lower, "fruit", 1, true) then return true end
	for _, fname in ipairs(FRUIT_KEYWORDS) do
		if string.find(lower, fname, 1, true)
			and not string.find(lower, "talon", 1, true)
			and not string.find(lower, "storm", 1, true) then
			return true
		end
	end
	return false
end

local function getGuiParent()
	if type(gethui) == "function" then
		local ok, h = pcall(gethui)
		if ok and h then return h end
	end
	return player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 5)
end

local parentGui = getGuiParent()
pcall(function()
	for _, n in ipairs({ "ZezFastAttackGui", "KingFastAttackGui", "ZezAutoFarmGui" }) do
		if parentGui and parentGui:FindFirstChild(n) then parentGui[n]:Destroy() end
		local pg = player:FindFirstChildOfClass("PlayerGui")
		if pg and pg:FindFirstChild(n) then pg[n]:Destroy() end
	end
	local plat = Workspace:FindFirstChild("KingWaterPlatform")
	if plat then plat:Destroy() end
end)

local screenGui = Instance.new("ScreenGui")
screenGui.Name, screenGui.ResetOnSpawn, screenGui.IgnoreGuiInset, screenGui.DisplayOrder = "ZezFastAttackGui", false, true, 999999
screenGui.Parent = parentGui

local function round(i, r) local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, r); c.Parent = i end
local function stroke(i, col, th, tr)
	local s = Instance.new("UIStroke"); s.Color, s.Thickness, s.Transparency = col, th, tr or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border; s.Parent = i
end
local function bindClick(btn, fn)
	local busy = false
	btn.MouseButton1Click:Connect(function()
		if scriptUnloaded or busy then return end
		busy = true; pcall(fn); task.defer(function() busy = false end)
	end)
end

local zezButton = Instance.new("TextButton")
zezButton.Size, zezButton.Position = UDim2.fromOffset(ICON_SIZE, ICON_SIZE), UDim2.fromOffset(16, 140)
zezButton.BackgroundColor3, zezButton.TextColor3 = Color3.fromRGB(28, 6, 10), Color3.fromRGB(255, 32, 48)
zezButton.Font, zezButton.TextSize, zezButton.Text, zezButton.BorderSizePixel = Enum.Font.SourceSansBold, 14, "ZEZ", 0
zezButton.Parent = screenGui; round(zezButton, 7); stroke(zezButton, Color3.fromRGB(255, 32, 48), 1.6, 0.05)

local MAIN_W, MAIN_H = 382, 392
local mainFrame = Instance.new("Frame")
mainFrame.Size, mainFrame.Position = UDim2.fromOffset(MAIN_W, MAIN_H), UDim2.fromOffset(72, 140)
mainFrame.BackgroundColor3, mainFrame.BorderSizePixel, mainFrame.Active, mainFrame.Visible = Color3.fromRGB(12, 12, 12), 0, true, false
mainFrame.Parent = screenGui; round(mainFrame, 10); stroke(mainFrame, Color3.fromRGB(90, 20, 28), 1.2)

local gateFrame = Instance.new("Frame")
gateFrame.Size, gateFrame.AnchorPoint, gateFrame.Position = UDim2.fromOffset(356, 224), Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
gateFrame.BackgroundColor3, gateFrame.BorderSizePixel, gateFrame.Active, gateFrame.Visible = Color3.fromRGB(16, 14, 16), 0, true, (not hasBypass)
gateFrame.Parent = screenGui; round(gateFrame, 12); stroke(gateFrame, Color3.fromRGB(255, 36, 54), 1.5)

local gateTitle = Instance.new("TextLabel")
gateTitle.Size, gateTitle.Position, gateTitle.BackgroundTransparency = UDim2.new(1, -20, 0, 30), UDim2.fromOffset(10, 10), 1
gateTitle.Text, gateTitle.TextColor3, gateTitle.Font, gateTitle.TextSize = "ZEZ Login", Color3.fromRGB(255, 70, 90), Enum.Font.SourceSansBold, 18
gateTitle.Parent = gateFrame

local gateNote = Instance.new("TextLabel")
gateNote.Size, gateNote.Position, gateNote.BackgroundTransparency = UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 38), 1
gateNote.Text, gateNote.TextColor3, gateNote.Font, gateNote.TextSize = "Enter the script password", Color3.fromRGB(255, 225, 130), Enum.Font.SourceSansBold, 14
gateNote.Parent = gateFrame

local passBox = Instance.new("TextBox")
passBox.Size, passBox.Position = UDim2.new(1, -28, 0, 42), UDim2.fromOffset(14, 70)
passBox.BackgroundColor3, passBox.TextColor3, passBox.Text, passBox.PlaceholderText = Color3.fromRGB(28, 28, 32), Color3.new(1, 1, 1), "", "Password"
passBox.Font, passBox.TextSize, passBox.ClearTextOnFocus, passBox.BorderSizePixel = Enum.Font.SourceSansBold, 14, false, 0
passBox.Parent = gateFrame; round(passBox, 8); stroke(passBox, Color3.fromRGB(80, 80, 90), 1)

local gateStatus = Instance.new("TextLabel")
gateStatus.Size, gateStatus.Position, gateStatus.BackgroundTransparency = UDim2.new(1, -28, 0, 34), UDim2.fromOffset(14, 120), 1
gateStatus.TextColor3, gateStatus.Font, gateStatus.TextSize, gateStatus.TextWrapped = Color3.fromRGB(255, 120, 120), Enum.Font.SourceSansBold, 13, true
gateStatus.Text = "Enter the correct password to unlock."
gateStatus.Parent = gateFrame

local gateBtn = Instance.new("TextButton")
gateBtn.Size, gateBtn.Position = UDim2.new(1, -28, 0, 42), UDim2.fromOffset(14, 164)
gateBtn.BackgroundColor3, gateBtn.TextColor3, gateBtn.Text, gateBtn.BorderSizePixel = Color3.fromRGB(165, 24, 42), Color3.new(1, 1, 1), "Login", 0
gateBtn.Font, gateBtn.TextSize = Enum.Font.SourceSansBold, 16; gateBtn.Parent = gateFrame; round(gateBtn, 8)

local banFrame = Instance.new("Frame")
banFrame.Size, banFrame.AnchorPoint, banFrame.Position = UDim2.fromOffset(340, 185), Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
banFrame.BackgroundColor3, banFrame.BorderSizePixel, banFrame.Active, banFrame.Visible = Color3.fromRGB(24, 10, 14), 0, true, false
banFrame.Parent = screenGui; round(banFrame, 12); stroke(banFrame, Color3.fromRGB(255, 38, 60), 2)

local banTitle = Instance.new("TextLabel")
banTitle.Size, banTitle.Position, banTitle.BackgroundTransparency = UDim2.new(1, -20, 0, 46), UDim2.fromOffset(10, 18), 1
banTitle.Text, banTitle.TextColor3, banTitle.Font, banTitle.TextSize = "You are banned", Color3.fromRGB(255, 65, 85), Enum.Font.SourceSansBold, 28
banTitle.Parent = banFrame

local banReasonLbl = Instance.new("TextLabel")
banReasonLbl.Size, banReasonLbl.Position, banReasonLbl.BackgroundTransparency = UDim2.new(1, -24, 0, 64), UDim2.fromOffset(12, 74), 1
banReasonLbl.Text, banReasonLbl.TextColor3, banReasonLbl.Font, banReasonLbl.TextSize, banReasonLbl.TextWrapped = "Access to ZEZ script has been revoked.", Color3.fromRGB(235, 210, 215), Enum.Font.SourceSansBold, 15, true
banReasonLbl.Parent = banFrame

local banCloseBtn = Instance.new("TextButton")
banCloseBtn.Size, banCloseBtn.Position = UDim2.fromOffset(130, 34), UDim2.new(0.5, -65, 1, -44)
banCloseBtn.BackgroundColor3, banCloseBtn.TextColor3, banCloseBtn.Text, banCloseBtn.BorderSizePixel = Color3.fromRGB(145, 22, 36), Color3.new(1, 1, 1), "Close UI", 0
banCloseBtn.Font, banCloseBtn.TextSize = Enum.Font.SourceSansBold, 14; banCloseBtn.Parent = banFrame; round(banCloseBtn, 8)

local function positionMainNearIcon()
	local vp = (camera and camera.ViewportSize) or Vector2.new(1280, 720)
	local p, s = zezButton.AbsolutePosition, zezButton.AbsoluteSize
	local x = p.X + s.X + 10
	if x + MAIN_W > vp.X - 8 then x = math.max(8, p.X - MAIN_W - 10) end
	mainFrame.Position = UDim2.fromOffset(x, math.clamp(p.Y, 8, math.max(8, vp.Y - MAIN_H - 8)))
end
task.defer(positionMainNearIcon)

local unloadBtn = Instance.new("TextButton")
unloadBtn.Size, unloadBtn.Position = UDim2.fromOffset(28, 28), UDim2.new(1, -36, 0, 8)
unloadBtn.BackgroundColor3, unloadBtn.TextColor3 = Color3.fromRGB(90, 16, 24), Color3.fromRGB(255, 130, 140)
unloadBtn.Font, unloadBtn.TextSize, unloadBtn.Text, unloadBtn.BorderSizePixel = Enum.Font.SourceSansBold, 18, "X", 0
unloadBtn.Parent = mainFrame; round(unloadBtn, 7)

local confirmFrame = Instance.new("Frame")
confirmFrame.Size, confirmFrame.AnchorPoint, confirmFrame.Position = UDim2.fromOffset(236, 132), Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5)
confirmFrame.BackgroundColor3, confirmFrame.BorderSizePixel, confirmFrame.Active, confirmFrame.Visible = Color3.fromRGB(22, 12, 14), 0, true, false
confirmFrame.Parent = mainFrame; round(confirmFrame, 10); stroke(confirmFrame, Color3.fromRGB(200, 40, 60), 1.5)

local confirmTitle = Instance.new("TextLabel")
confirmTitle.Size, confirmTitle.Position, confirmTitle.BackgroundTransparency = UDim2.new(1, -16, 0, 48), UDim2.fromOffset(8, 10), 1
confirmTitle.Text, confirmTitle.TextColor3, confirmTitle.TextWrapped = "Remove script & disable all?", Color3.fromRGB(245, 245, 245), true
confirmTitle.Font, confirmTitle.TextSize = Enum.Font.SourceSansBold, 16; confirmTitle.Parent = confirmFrame

local function makeConfirmBtn(txt, xScale, col, txtCol, fn)
	local b = Instance.new("TextButton")
	b.Size, b.Position = UDim2.new(0.42, 0, 0, 38), UDim2.new(xScale, 0, 1, -50)
	b.BackgroundColor3, b.TextColor3, b.Text, b.BorderSizePixel = col, txtCol, txt, 0
	b.Font, b.TextSize = Enum.Font.SourceSansBold, 16; b.Parent = confirmFrame; round(b, 8); bindClick(b, fn)
end

local tabs, pages = {}, {}
local tabNames = isAdmin
	and { "THE SEA", "FAST ATTACK", "PVP", "AUTO FARM", "Quality", "ADMIN" }
	or { "THE SEA", "FAST ATTACK", "PVP", "AUTO FARM", "Quality" }

for idx, name in ipairs(tabNames) do
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1 / #tabNames, -4, 0, 30)
	b.Position = UDim2.new((idx - 1) / #tabNames, 2, 0, 42)
	b.Font, b.TextSize, b.Text, b.BorderSizePixel = Enum.Font.SourceSansBold, (isAdmin and 8 or 9.5), name, 0
	b.Parent = mainFrame; round(b, 7); tabs[name] = b

	local p = Instance.new("Frame")
	p.Size, p.Position, p.BackgroundTransparency = UDim2.new(1, -24, 1, -84), UDim2.fromOffset(12, 78), 1
	p.Parent = mainFrame; pages[name] = p
end

local function styleToggle(btn, active, txt)
	btn.Text = txt .. (active and ": ON" or ": OFF")
	btn.TextColor3 = active and Color3.fromRGB(90, 255, 140) or Color3.fromRGB(255, 90, 90)
	btn.BackgroundColor3 = active and Color3.fromRGB(20, 42, 28) or Color3.fromRGB(28, 28, 28)
end
local function makeToggle(parent, baseTxt, y, h, size, active, onClick)
	local b = Instance.new("TextButton")
	b.Size, b.Position, b.Font, b.TextSize, b.BorderSizePixel = UDim2.new(1, 0, 0, h), UDim2.fromOffset(0, y), Enum.Font.SourceSansBold, size, 0
	b.Parent = parent; round(b, 8); styleToggle(b, active, baseTxt); bindClick(b, function() onClick(b) end); return b
end

local function makeSlider(parent, y, h, minVal, maxVal, step, initialVal, formatFn, onChange)
	local resetWidth = 58
	local card = Instance.new("Frame")
	card.Size, card.Position, card.BackgroundColor3, card.BorderSizePixel =
		UDim2.new(1, -(resetWidth + 6), 0, h), UDim2.fromOffset(0, y), Color3.fromRGB(20, 20, 20), 0
	card.Parent = parent; round(card, 8); stroke(card, Color3.fromRGB(55, 55, 55), 1)

	local restartBtn = Instance.new("TextButton")
	restartBtn.Size, restartBtn.Position, restartBtn.BackgroundColor3, restartBtn.TextColor3, restartBtn.BorderSizePixel =
		UDim2.fromOffset(resetWidth, h), UDim2.new(1, -resetWidth, 0, y), Color3.fromRGB(38, 18, 22), Color3.fromRGB(255, 165, 175), 0
	restartBtn.Font, restartBtn.TextSize, restartBtn.Text = Enum.Font.SourceSansBold, 12, "Restart"
	restartBtn.Parent = parent; round(restartBtn, 8); stroke(restartBtn, Color3.fromRGB(120, 35, 45), 1)

	local lbl = Instance.new("TextLabel")
	lbl.Size, lbl.Position, lbl.BackgroundTransparency = UDim2.new(1, -16, 0, 20), UDim2.fromOffset(8, 4), 1
	lbl.Text, lbl.TextColor3, lbl.Font, lbl.TextSize, lbl.TextXAlignment =
		formatFn(initialVal), Color3.fromRGB(245, 245, 245), Enum.Font.SourceSansBold, 14, Enum.TextXAlignment.Left
	lbl.Parent = card

	local hitbox = Instance.new("TextButton")
	hitbox.Size, hitbox.Position, hitbox.BackgroundTransparency, hitbox.Text, hitbox.AutoButtonColor =
		UDim2.new(1, -16, 0, h - 26), UDim2.fromOffset(8, 24), 1, "", false
	hitbox.Parent = card

	local bg = Instance.new("Frame")
	bg.Size, bg.Position, bg.BackgroundColor3, bg.BorderSizePixel =
		UDim2.new(1, 0, 0, 12), UDim2.new(0, 0, 0.5, -6), Color3.fromRGB(38, 38, 38), 0
	bg.Parent = hitbox; round(bg, 6)

	local initRatio = math.clamp((initialVal - minVal) / (maxVal - minVal), 0, 1)
	local fill = Instance.new("Frame")
	fill.Size, fill.BackgroundColor3, fill.BorderSizePixel = UDim2.new(initRatio, 0, 1, 0), Color3.fromRGB(255, 36, 54), 0
	fill.Parent = bg; round(fill, 6)

	local knob = Instance.new("Frame")
	knob.Size, knob.AnchorPoint, knob.Position = UDim2.fromOffset(18, 20), Vector2.new(0.5, 0.5), UDim2.new(initRatio, 0, 0.5, 0)
	knob.BackgroundColor3, knob.BorderSizePixel = Color3.new(1, 1, 1), 0; knob.Parent = bg; round(knob, 5)

	local function setValue(val)
		local snapped = math.floor((val - minVal) / step + 0.5) * step + minVal
		snapped = math.clamp(tonumber(string.format("%.4f", snapped)), minVal, maxVal)
		local fr = (snapped - minVal) / (maxVal - minVal)
		fill.Size = UDim2.new(fr, 0, 1, 0)
		knob.Position = UDim2.new(fr, 0, 0.5, 0)
		lbl.Text = formatFn(snapped)
		onChange(snapped)
	end

	bindClick(restartBtn, function() setValue(initialVal) end)

	local sliding = false
	local function setFromX(posX)
		if bg.AbsoluteSize.X <= 0 then return end
		local r = math.clamp((posX - bg.AbsolutePosition.X) / bg.AbsoluteSize.X, 0, 1)
		setValue(minVal + r * (maxVal - minVal))
	end

	hitbox.InputBegan:Connect(function(i)
		if not scriptUnloaded and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
			sliding = true; setFromX(i.Position.X)
		end
	end)
	trackConn(UserInputService.InputChanged:Connect(function(i)
		if not scriptUnloaded and sliding and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			setFromX(i.Position.X)
		end
	end))
	trackConn(UserInputService.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then sliding = false end
	end))
	return lbl, setValue
end

local refreshAdminList = nil
local function refreshTabs()
	local show = isLoggedIn and (not isBannedLocked) and (not confirmFrame.Visible)
	for name, p in pairs(pages) do
		local active = (state.activeTab == name)
		p.Visible, tabs[name].BackgroundColor3, tabs[name].TextColor3 = show and active,
			active and Color3.fromRGB(68, 16, 24) or Color3.fromRGB(20, 20, 20),
			active and Color3.fromRGB(255, 90, 105) or Color3.fromRGB(150, 150, 150)
	end
	if state.activeTab ~= "AUTO FARM" and dropdownOpen then
		dropdownOpen = false
		local df = pages["AUTO FARM"] and pages["AUTO FARM"]:FindFirstChild("BossDropdown")
		if df then df.Visible = false end
	end
	if show and isAdmin and state.activeTab == "ADMIN" and type(refreshAdminList) == "function" then
		task.spawn(refreshAdminList)
	end
end
refreshTabs()
for name, t in pairs(tabs) do bindClick(t, function() state.activeTab = name; refreshTabs() end) end

-- THE SEA
local seaPage = pages["THE SEA"]
makeSlider(seaPage, 4, 74, 0, MAX_BOAT_SPEED, 1, state.boatSpeed,
	function(v) return string.format("Boat Speed: %d / %d", v, MAX_BOAT_SPEED) end,
	function(v) state.boatSpeed = v end)
makeToggle(seaPage, "Walk on Water", 92, 44, 15, state.walkOnWater, function(b) state.walkOnWater = not state.walkOnWater; styleToggle(b, state.walkOnWater, "Walk on Water") end)
makeToggle(seaPage, "Boat Speed", 148, 44, 15, state.boatSpeedEnabled, function(b) state.boatSpeedEnabled = not state.boatSpeedEnabled; styleToggle(b, state.boatSpeedEnabled, "Boat Speed") end)

-- FAST ATTACK
local attackPage = pages["FAST ATTACK"]
makeToggle(attackPage, "Fast Attack", 0, 36, 15, state.fastAttack, function(b) state.fastAttack = not state.fastAttack; styleToggle(b, state.fastAttack, "Fast Attack") end)
makeToggle(attackPage, "Multi-Target All", 42, 30, 14, state.multiTarget, function(b) state.multiTarget = not state.multiTarget; styleToggle(b, state.multiTarget, "Multi-Target All") end)
makeToggle(attackPage, "Auto on Proximity", 78, 30, 14, state.autoProximity, function(b) state.autoProximity = not state.autoProximity; styleToggle(b, state.autoProximity, "Auto on Proximity") end)
makeToggle(attackPage, "Auto-Face NPC", 114, 30, 14, state.autoFace, function(b) state.autoFace = not state.autoFace; styleToggle(b, state.autoFace, "Auto-Face NPC") end)
makeSlider(attackPage, 152, 62, 0.02, 0.50, 0.01, state.attackDelay, function(v) return string.format("Attack Delay: %.2fs / 0.50s", v) end, function(v) state.attackDelay = v end)
makeSlider(attackPage, 222, 62, 10, 300, 5, state.attackRange, function(v) return string.format("Attack Range: %d / 300", v) end, function(v) state.attackRange = v end)

-- ESP Players
local function getBodyAimPart(character)
	if not character then return nil end
	return character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso") or character:FindFirstChild("HumanoidRootPart") or character:FindFirstChild("Head")
end
local function getTeamColor(plr)
	local t = plr.Team and string.lower(plr.Team.Name) or ""
	return string.find(t, "marine", 1, true) and Color3.fromRGB(56, 218, 255) or Color3.fromRGB(255, 42, 85)
end
local function clearEsp()
	for _, plr in ipairs(Players:GetPlayers()) do
		local body = plr.Character and getBodyAimPart(plr.Character)
		local ex = body and body:FindFirstChild("HamoPlayerESP")
		if ex then pcall(function() ex:Destroy() end) end
	end
end
local function updateEsp(myRoot)
	if scriptUnloaded or not isLoggedIn or isBannedLocked or not state.espPlayers then clearEsp(); return end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= player and plr.Character then
			local body = getBodyAimPart(plr.Character)
			local hum = plr.Character:FindFirstChildOfClass("Humanoid")
			local sameTeam = state.pvpTeamCheck and plr.Team == player.Team
			if body and hum and hum.Health > 0 and not sameTeam then
				local bill = body:FindFirstChild("HamoPlayerESP")
				if not bill then
					bill = Instance.new("BillboardGui")
					bill.Name, bill.Adornee, bill.Size, bill.StudsOffset, bill.AlwaysOnTop, bill.MaxDistance =
						"HamoPlayerESP", body, UDim2.new(0, 220, 0, 40), Vector3.new(0, 2.7, 0), true, math.huge
					bill.Parent = body
					local lbl = Instance.new("TextLabel")
					lbl.Name, lbl.Size, lbl.BackgroundTransparency, lbl.TextStrokeTransparency, lbl.Font, lbl.TextSize =
						"Label", UDim2.new(1, 0, 1, 0), 1, 0.2, Enum.Font.Code, 13
					lbl.Parent = bill
				else
					bill.MaxDistance = math.huge
				end
				local lbl = bill:FindFirstChild("Label")
				if lbl then
					lbl.TextColor3 = getTeamColor(plr)
					lbl.Text = myRoot and string.format(">[ %s | %dm ]", plr.Name, math.floor((myRoot.Position - body.Position).Magnitude)) or string.format(">[ %s ]", plr.Name)
				end
			elseif body and body:FindFirstChild("HamoPlayerESP") then
				pcall(function() body.HamoPlayerESP:Destroy() end)
			end
		end
	end
end
trackConn(Players.PlayerRemoving:Connect(function(plr)
	local body = plr.Character and getBodyAimPart(plr.Character)
	if body and body:FindFirstChild("HamoPlayerESP") then pcall(function() body.HamoPlayerESP:Destroy() end) end
end))

-- PVP
local pvpPage = pages["PVP"]
makeToggle(pvpPage, "Silent (360)", 0, 30, 14, state.silentAim, function(b) state.silentAim = not state.silentAim; styleToggle(b, state.silentAim, "Silent (360)") end)
makeToggle(pvpPage, "Cam Lock", 34, 28, 13, state.camAimbot, function(b) state.camAimbot = not state.camAimbot; styleToggle(b, state.camAimbot, "Cam Lock") end)
makeToggle(pvpPage, "ESP Players", 66, 28, 13, state.espPlayers, function(b)
	state.espPlayers = not state.espPlayers; styleToggle(b, state.espPlayers, "ESP Players")
	if not state.espPlayers then clearEsp() else pcall(updateEsp, player.Character and player.Character:FindFirstChild("HumanoidRootPart")) end
end)
makeToggle(pvpPage, "Team Check", 98, 28, 13, state.pvpTeamCheck, function(b) state.pvpTeamCheck = not state.pvpTeamCheck; styleToggle(b, state.pvpTeamCheck, "Team Check") end)
local pvpPartBtn = makeToggle(pvpPage, "Target: Head", 130, 28, 13, false, function(b)
	state.pvpTargetPart = (state.pvpTargetPart == "Head") and "HumanoidRootPart" or "Head"
	b.Text = "Target: " .. (state.pvpTargetPart == "Head" and "Head" or "Body")
end)
pvpPartBtn.TextColor3, pvpPartBtn.BackgroundColor3 = Color3.fromRGB(160, 220, 255), Color3.fromRGB(24, 34, 48)
makeSlider(pvpPage, 164, 58, 50, 1000, 10, state.pvpMaxDist, function(v) return string.format("Max Dist: %d / 1000", v) end, function(v) state.pvpMaxDist = v end)
makeSlider(pvpPage, 228, 58, 0.05, 1.00, 0.05, state.pvpSmoothness, function(v) return string.format("Smooth: %.2f / 1.00", v) end, function(v) state.pvpSmoothness = v end)

-- AUTO FARM
local farmPage = pages["AUTO FARM"]

local function detectSea()
	local pid = game.PlaceId
	if pid == 2753915549 then currentSea = "Sea1"
	elseif pid == 4442272183 then currentSea = "Sea2"
	elseif pid == 7449423635 then currentSea = "Sea3" end
	return currentSea
end

local function getSeaBossList()
	local sea = detectSea()
	return BOSS_BY_SEA[sea] or BOSS_BY_SEA.Sea3
end

local function getEventLabel()
	local sea = detectSea()
	if sea == "Sea2" then return "Auto Farm Factory"
	elseif sea == "Sea3" then return "Auto Farm Pirate" end
	return "No Sea Event (Sea1)"
end

local function isSeaOrWaterName(name)
	local n = string.lower(name or "")
	return string.find(n, "sea", 1, true) or string.find(n, "ocean", 1, true) or string.find(n, "water", 1, true)
		or string.find(n, "lobby", 1, true) or string.find(n, "boat", 1, true) or string.find(n, "ship", 1, true)
		or string.find(n, "spawn", 1, true)
end

local function isCastlePirate(hrp)
	if not hrp then return false end
	local flatCastle = Vector3.new(CASTLE_POS.X, 0, CASTLE_POS.Z)
	local flatPos = Vector3.new(hrp.Position.X, 0, hrp.Position.Z)
	return (flatPos - flatCastle).Magnitude <= CASTLE_RADIUS
end

local function isFactoryCore(model, hrp)
	if not model then return false end
	local n = string.lower(model.Name or "")
	if string.find(n, "core", 1, true) or string.find(n, "factory", 1, true) then return true end
	if hrp then
		local flatFactory = Vector3.new(FACTORY_POS.X, 0, FACTORY_POS.Z)
		local flatPos = Vector3.new(hrp.Position.X, 0, hrp.Position.Z)
		if (flatPos - flatFactory).Magnitude <= FACTORY_RADIUS then return true end
	end
	return false
end

local function isHunterModel(model)
	if not model or not model:IsA("Model") then return false end
	local n = string.lower(model.Name or "")
	return string.find(n, "diablo", 1, true) ~= nil or string.find(n, "deandre", 1, true) ~= nil or string.find(n, "urban", 1, true) ~= nil
end

local function isBossModel(model, hum)
	if not model or not model:IsA("Model") or isHunterModel(model) then return false end
	if not hum or hum.Health <= 0 then return false end
	local n = string.lower(model.Name or "")
	for _, bName in ipairs(getSeaBossList()) do
		local bl = string.lower(bName)
		if n == bl or string.find(n, bl, 1, true) then return true end
	end
	return false
end

local function getModelPosSafe(model)
	if not model then return nil, nil end
	local hrp = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	if hrp and hrp:IsA("BasePart") then return hrp.Position, hrp end
	local ok, cf = pcall(function() return model:GetPivot() end)
	if ok and cf then return cf.Position, nil end
	return nil, nil
end

local function hasActiveRaidTimerGui()
	local ok, found = pcall(function()
		local pg = player:FindFirstChildOfClass("PlayerGui")
		if not pg then return false end
		for _, v in ipairs(pg:GetDescendants()) do
			if v:IsA("TextLabel") and v.Visible and v.AbsoluteSize.X > 0 and v.AbsoluteSize.Y > 0 then
				local full = string.lower(v:GetFullName())
				if string.find(full, "raid", 1, true) then
					local txt = string.lower(v.Text or "")
					if string.match(txt, "%d+:%d%d") or string.find(txt, "island", 1, true) then return true end
				end
			end
		end
		return false
	end)
	return ok and found
end

local function hasRaidIslandMarkers()
	local wo = Workspace:FindFirstChild("_WorldOrigin")
	local locs = wo and wo:FindFirstChild("Locations")
	if not locs then return false end
	for _, loc in ipairs(locs:GetChildren()) do
		local n = string.lower(loc.Name)
		if string.match(n, "^island%s*%d+$") and not isSeaOrWaterName(n) then return true end
	end
	return false
end

local function isInsideRaid()
	return hasActiveRaidTimerGui() or hasRaidIslandMarkers()
end

local function commF()
	local r = ReplicatedStorage:FindFirstChild("Remotes")
	return r and r:FindFirstChild("CommF_")
end

local function collectEnemies(nameFilter, maxRange)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local folder = Workspace:FindFirstChild("Enemies")
	if not (root and folder) then return {} end
	local list = {}
	for _, m in ipairs(folder:GetChildren()) do
		if (not nameFilter) or (string.lower(m.Name) == string.lower(nameFilter)) then
			local hum = m:FindFirstChildOfClass("Humanoid")
			local hrp = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
			if hum and hum.Health > 0 and hrp then
				local d = (hrp.Position - root.Position).Magnitude
				if d <= (maxRange or math.huge) then
					list[#list + 1] = { model = m, hrp = hrp, dist = d, isBoss = isBossModel(m, hum) }
				end
			end
		end
	end
	table.sort(list, function(a, b) return a.dist < b.dist end)
	return list
end

local function collectEventTargets(maxRange)
	local sea = detectSea()
	if sea == "Sea1" then return {} end
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local folder = Workspace:FindFirstChild("Enemies")
	if not folder then return {} end
	local list = {}
	for _, m in ipairs(folder:GetChildren()) do
		local hum = m:FindFirstChildOfClass("Humanoid")
		local hrp = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
		if hum and hum.Health > 0 and hrp then
			local match = (sea == "Sea2" and isFactoryCore(m, hrp)) or (sea == "Sea3" and isCastlePirate(hrp))
			if match then
				local d = root and (hrp.Position - root.Position).Magnitude or 0
				if d <= (maxRange or math.huge) then
					list[#list + 1] = { model = m, hrp = hrp, dist = d, isBoss = isBossModel(m, hum) }
				end
			end
		end
	end
	table.sort(list, function(a, b) return a.dist < b.dist end)
	return list
end

local function collectBossTargets(selectedName, maxRange, allowReplicated)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local list, seen = {}, {}
	local targetLower = selectedName and string.lower(selectedName) or "auto"
	local function scan(container)
		if not container then return end
		for _, m in ipairs(container:GetChildren()) do
			if not seen[m] and m:IsA("Model") then
				local hum = m:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 and isBossModel(m, hum) then
					local mn = string.lower(m.Name)
					local match = (targetLower == "auto") or (mn == targetLower) or (string.find(mn, targetLower, 1, true) ~= nil)
					if match then
						local pos, hrp = getModelPosSafe(m)
						if pos then
							local d = root and (pos - root.Position).Magnitude or 0
							if d <= (maxRange or math.huge) then
								seen[m] = true
								list[#list + 1] = { model = m, hrp = hrp, pos = pos, dist = d, isBoss = true }
							end
						end
					end
				end
			end
		end
	end
	scan(Workspace:FindFirstChild("Enemies"))
	if allowReplicated then scan(ReplicatedStorage) end
	table.sort(list, function(a, b) return a.dist < b.dist end)
	return list
end

local function collectHunterTargets(maxRange, allowReplicated)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local list, seen = {}, {}
	local function scan(container)
		if not container then return end
		for _, m in ipairs(container:GetChildren()) do
			if not seen[m] and isHunterModel(m) then
				local hum = m:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					local pos, hrp = getModelPosSafe(m)
					if pos then
						local d = root and (pos - root.Position).Magnitude or 0
						if d <= (maxRange or math.huge) then
							seen[m] = true
							list[#list + 1] = { model = m, hrp = hrp, pos = pos, dist = d, isBoss = true }
						end
					end
				end
			end
		end
	end
	scan(Workspace:FindFirstChild("Enemies"))
	if allowReplicated then scan(ReplicatedStorage) end
	table.sort(list, function(a, b) return a.dist < b.dist end)
	return list
end

local function collectRaidTargets(maxRange)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not root then return {} end
	local list, seen = {}, {}
	local folder = Workspace:FindFirstChild("Enemies")
	if folder then
		for _, m in ipairs(folder:GetChildren()) do
			local hum = m:FindFirstChildOfClass("Humanoid")
			local hrp = m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart
			if hum and hum.Health > 0 and hrp then
				local d = (hrp.Position - root.Position).Magnitude
				if d <= (maxRange or math.huge) then
					seen[m] = true
					list[#list + 1] = { model = m, hrp = hrp, dist = d, isBoss = isBossModel(m, hum) }
				end
			end
		end
	end
	for _, dObj in ipairs(Workspace:GetDescendants()) do
		if dObj:IsA("Humanoid") and dObj.Health > 0 then
			local model = dObj.Parent
			if model and not seen[model] and model ~= player.Character and not Players:GetPlayerFromCharacter(model) then
				local hrp = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
				if hrp then
					local dist = (hrp.Position - root.Position).Magnitude
					if dist <= (maxRange or math.huge) then
						seen[model] = true
						list[#list + 1] = { model = model, hrp = hrp, dist = dist, isBoss = isBossModel(model, dObj) }
					end
				end
			end
		end
	end
	table.sort(list, function(a, b)
		if a.isBoss ~= b.isBoss then return a.isBoss end
		return a.dist < b.dist
	end)
	return list
end

local function refreshBossList()
	detectSea()
	local seen, list = { ["auto"] = true }, { "Auto" }
	local function scanAlive(container)
		if not container then return end
		for _, m in ipairs(container:GetChildren()) do
			if m:IsA("Model") then
				local hum = m:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 and isBossModel(m, hum) then
					local k = string.lower(m.Name)
					if not seen[k] then seen[k] = true; list[#list + 1] = m.Name end
				end
			end
		end
	end
	scanAlive(Workspace:FindFirstChild("Enemies"))
	scanAlive(ReplicatedStorage)
	bossList = list
	local found = false
	for _, name in ipairs(bossList) do
		if string.lower(name) == string.lower(farmState.selectedBoss) then
			farmState.selectedBoss = name; found = true; break
		end
	end
	if not found then farmState.selectedBoss = "Auto" end
end

local function isFarmActive()
	if scriptUnloaded or not isLoggedIn or isBannedLocked then return false end
	if farmState.autoFarmLevel or farmState.autoFarmBoss or farmState.autoFarmHunter or farmState.autoFarmEvent then return true end
	if farmState.autoFarmRaid and isInsideRaid() then return true end
	return false
end

local function clearFlightRig()
	if flightBV then pcall(function() flightBV:Destroy() end); flightBV = nil end
	if flightBG then pcall(function() flightBG:Destroy() end); flightBG = nil end
end

local function applyNoClip(char, enabled)
	if not char then return end
	if enabled then
		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") then
				if savedCollision[part] == nil then savedCollision[part] = part.CanCollide end
				part.CanCollide = false
			end
		end
	else
		for part, prev in pairs(savedCollision) do
			if part and part.Parent then pcall(function() part.CanCollide = prev end) end
		end
		table.clear(savedCollision)
	end
end

local function ensureFlightRig(root)
	if not root then return end
	if not flightBV or flightBV.Parent ~= root then
		if flightBV then pcall(function() flightBV:Destroy() end) end
		flightBV = Instance.new("BodyVelocity")
		flightBV.Name, flightBV.MaxForce, flightBV.Velocity, flightBV.Parent = "ZezFlightVelocity", Vector3.new(1e6, 1e6, 1e6), Vector3.zero, root
	end
	if not flightBG or flightBG.Parent ~= root then
		if flightBG then pcall(function() flightBG:Destroy() end) end
		flightBG = Instance.new("BodyGyro")
		flightBG.Name, flightBG.MaxTorque, flightBG.P, flightBG.D, flightBG.CFrame, flightBG.Parent =
			"ZezFlightGyro", Vector3.new(1e5, 1e5, 1e5), 8000, 400, root.CFrame, root
	end
end

local function stopAllFarmMotion()
	flightGoal, lockedRaidGoal, lockedRaidKey = nil, nil, nil
	noEnemyTicks = 0
	bossEngaged, hunterEngaged, eventEngaged = false, false, false
	clearFlightRig()
	activeQuestMob = nil
	table.clear(clearedIslandCenters)
	table.clear(visitedRaidIslands)
	applyNoClip(player.Character, false)
end

local function sanitizePos(pos, currentY)
	local y = pos.Y
	if y >= -50 and y < 40 then y = 40 end
	if currentY and currentY > 70 and y >= -50 and y < currentY - 85 then y = math.max(y, currentY - 45) end
	return Vector3.new(pos.X, y, pos.Z)
end

local function getBotOffsetPos(hrp)
	local look = hrp.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	flatLook = (flatLook.Magnitude < 0.01) and Vector3.new(0, 0, -1) or flatLook.Unit
	return hrp.Position - (flatLook * math.max(farmState.botDistance, 0)) + Vector3.new(0, farmState.farmHeight, 0)
end

local function flyTo(pos)
	if not isFarmActive() or not pos then return end
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not root then return end
	flightGoal = sanitizePos(pos, root.Position.Y)
end

local function getPlayerLevel()
	local ok, lv = pcall(function() return player.Data.Level.Value end)
	return (ok and tonumber(lv)) or 1
end

local function getBestQuest()
	local sea = detectSea()
	local list = (sea == "Sea3" and QUEST_SEA3) or (sea == "Sea2" and QUEST_SEA2) or QUEST_SEA1
	local lv = getPlayerLevel()
	local best = list[1]
	for _, q in ipairs(list) do
		if q.level <= lv then best = q else break end
	end
	return best
end

local function isBlockedForSubmerged()
	local q = getBestQuest()
	if q.id ~= "SubmergedQuest1" then return false end
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	return (not root) or (root.Position.Y > -500)
end

local function requestHunterQuest()
	local remote = commF()
	if not remote then return end
	pcall(function() remote:InvokeServer("EliteHunter") end)
	pcall(function() remote:InvokeServer("HunterQuest", "StartQuest") end)
	pcall(function() remote:InvokeServer("HunterQuest") end)
	hunterQuestTaken = true
end

local function getFarmToolSafe()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not (char and hum) then return nil end
	local equipped = char:FindFirstChildOfClass("Tool")
	if equipped then return equipped end
	if farmState.respectManualTool and os.clock() < manualEquipUntil then return nil end
	local bp = player:FindFirstChild("Backpack")
	if bp then
		for _, t in ipairs(bp:GetChildren()) do
			if t:IsA("Tool") and not string.find(t.Name, "Microchip", 1, true) then
				pcall(function() hum:EquipTool(t) end)
				return t
			end
		end
	end
	return nil
end

local function filterClusterTargets(targets)
	if #targets <= 1 then return targets end
	local anchor = targets[1].hrp.Position
	local clustered = { targets[1] }
	for i = 2, #targets do
		if (targets[i].hrp.Position - anchor).Magnitude <= farmState.sameSpotRadius then
			clustered[#clustered + 1] = targets[i]
			if #clustered >= farmState.maxTargets then break end
		end
	end
	return clustered
end

local function attackFarmTargets(targets, tool)
	if not isFarmActive() or #targets == 0 or not tool then return end
	local valid = {}
	for i = 1, #targets do
		if targets[i].hrp then valid[#valid + 1] = targets[i] end
	end
	if #valid == 0 then return end
	local cluster = farmState.multiTarget and filterClusterTargets(valid) or { valid[1] }
	local net = ReplicatedStorage:FindFirstChild("Modules"); net = net and net:FindFirstChild("Net")
	if net then
		local regAtk, regHit = net:FindFirstChild("RE/RegisterAttack"), net:FindFirstChild("RE/RegisterHit")
		if regAtk then pcall(function() regAtk:FireServer(0.4) end) end
		if regHit then
			local payload = {}
			for i = 1, #cluster do payload[#payload + 1] = { cluster[i].model, cluster[i].hrp } end
			pcall(function() regHit:FireServer(cluster[1].hrp, payload) end)
			for i = 2, #cluster do
				pcall(function() regHit:FireServer(cluster[i].hrp, { { cluster[i].model, cluster[i].hrp } }) end)
			end
		end
	end
	pcall(function() tool:Activate() end)
end

-- واجهة AUTO FARM
detectSea()
refreshBossList()

local farmStatusLbl = Instance.new("TextLabel")
farmStatusLbl.Size, farmStatusLbl.Position = UDim2.new(1, 0, 0, 26), UDim2.fromOffset(0, 0)
fa
