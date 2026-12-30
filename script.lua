-- ZEZ Blox Fruits Script (Light String Encoding + Co-Admin Panel + Cloudflare Worker)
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
	return httpRequest({
		Url = API_BASE .. endpoint,
		Method = "POST",
		Headers = { ["Content-Type"] = "application/json", ["Authorization"] = "Bearer " .. ADMIN_TOKEN },
		Body = HttpService:JSONEncode({ userId = tostring(uid), reason = reason or "Banned by admin" }),
	})
end

local function apiSetCoAdmin(uid, name, shouldBeCoAdmin)
	local endpoint = shouldBeCoAdmin and "/coadmin" or "/uncoadmin"
	return httpRequest({
		Url = API_BASE .. endpoint,
		Method = "POST",
		Headers = { ["Content-Type"] = "application/json", ["Authorization"] = "Bearer " .. ADMIN_TOKEN },
		Body = HttpService:JSONEncode({ userId = tostring(uid), name = tostring(name), coAdmin = shouldBeCoAdmin == true }),
	})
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

local lastAttack, lastPvpScan, lastBoatScan, lastEspScan, lastBanCheck = 0, 0, 0, 0, 0
local targetIndex, currentPvpTarget, cachedBoatSeat = 0, nil, nil
local isLoggedIn, isBannedLocked = false, false

local function getGuiParent()
	if type(gethui) == "function" then
		local ok, h = pcall(gethui)
		if ok and h then return h end
	end
	return player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", 5)
end

local parentGui = getGuiParent()
pcall(function()
	for _, n in ipairs({ "ZezFastAttackGui", "KingFastAttackGui" }) do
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

local mainFrame = Instance.new("Frame")
mainFrame.Size, mainFrame.Position = UDim2.fromOffset(340, 384), UDim2.fromOffset(72, 140)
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
	if x + 340 > vp.X - 8 then x = math.max(8, p.X - 350) end
	mainFrame.Position = UDim2.fromOffset(x, math.clamp(p.Y, 8, math.max(8, vp.Y - 392)))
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
local tabNames = isAdmin and { "THE SEA", "FAST ATTACK", "PVP", "Quality", "ADMIN" } or { "THE SEA", "FAST ATTACK", "PVP", "Quality" }
for idx, name in ipairs(tabNames) do
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1 / #tabNames, -4, 0, 30)
	b.Position = UDim2.new((idx - 1) / #tabNames, 2, 0, 42)
	b.Font, b.TextSize, b.Text, b.BorderSizePixel = Enum.Font.SourceSansBold, (isAdmin and 9 or 11), name, 0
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

local refreshAdminList = nil
local function refreshTabs()
	local show = isLoggedIn and (not isBannedLocked) and (not confirmFrame.Visible)
	for name, p in pairs(pages) do
		local active = (state.activeTab == name)
		p.Visible, tabs[name].BackgroundColor3, tabs[name].TextColor3 = show and active,
			active and Color3.fromRGB(68, 16, 24) or Color3.fromRGB(20, 20, 20),
			active and Color3.fromRGB(255, 90, 105) or Color3.fromRGB(150, 150, 150)
	end
	if show and isAdmin and state.activeTab == "ADMIN" and type(refreshAdminList) == "function" then
		task.spawn(refreshAdminList)
	end
end
refreshTabs()
for name, t in pairs(tabs) do bindClick(t, function() state.activeTab = name; refreshTabs() end) end

-- THE SEA / FAST ATTACK / PVP / Quality (مبسطة وخفيفة)
makeToggle(pages["THE SEA"], "Walk on Water", 10, 42, 15, state.walkOnWater, function(b) state.walkOnWater = not state.walkOnWater; styleToggle(b, state.walkOnWater, "Walk on Water") end)
makeToggle(pages["THE SEA"], "Boat Speed", 62, 42, 15, state.boatSpeedEnabled, function(b) state.boatSpeedEnabled = not state.boatSpeedEnabled; styleToggle(b, state.boatSpeedEnabled, "Boat Speed") end)
makeToggle(pages["FAST ATTACK"], "Fast Attack", 10, 42, 15, state.fastAttack, function(b) state.fastAttack = not state.fastAttack; styleToggle(b, state.fastAttack, "Fast Attack") end)
makeToggle(pages["PVP"], "Silent (360)", 10, 42, 15, state.silentAim, function(b) state.silentAim = not state.silentAim; styleToggle(b, state.silentAim, "Silent (360)") end)
makeToggle(pages["Quality"], "Anti-Lag", 10, 42, 15, false, function(b)
	if state.AntiLagUsed then return end
	state.AntiLagUsed = true; Lighting.GlobalShadows, Lighting.FogEnd = false, 9e9
	styleToggle(b, true, "Anti-Lag")
end)

-- ADMIN PANEL (Co-Admin + Ban)
if isAdmin and pages["ADMIN"] then
	local adminPage = pages["ADMIN"]
	local refreshBtn = Instance.new("TextButton")
	refreshBtn.Size, refreshBtn.Position = UDim2.new(1, 0, 0, 28), UDim2.fromOffset(0, 0)
	refreshBtn.BackgroundColor3, refreshBtn.TextColor3 = Color3.fromRGB(45, 18, 24), Color3.fromRGB(255, 185, 195)
	refreshBtn.Font, refreshBtn.TextSize, refreshBtn.Text, refreshBtn.BorderSizePixel = Enum.Font.SourceSansBold, 13, "Refresh Users", 0
	refreshBtn.Parent = adminPage; round(refreshBtn, 6); stroke(refreshBtn, Color3.fromRGB(120, 35, 45), 1)

	local statusLbl = Instance.new("TextLabel")
	statusLbl.Size, statusLbl.Position, statusLbl.BackgroundTransparency = UDim2.new(1, 0, 0, 20), UDim2.fromOffset(0, 30), 1
	statusLbl.TextXAlignment, statusLbl.Font, statusLbl.TextSize = Enum.TextXAlignment.Left, Enum.Font.SourceSansBold, 12
	statusLbl.TextColor3, statusLbl.Text = Color3.fromRGB(190, 190, 200), "Ready"; statusLbl.Parent = adminPage

	local scroll = Instance.new("ScrollingFrame")
	scroll.Size, scroll.Position = UDim2.new(1, 0, 1, -54), UDim2.fromOffset(0, 54)
	scroll.BackgroundColor3, scroll.BorderSizePixel, scroll.ScrollBarThickness = Color3.fromRGB(16, 16, 18), 0, 5
	scroll.AutomaticCanvasSize, scroll.CanvasSize = Enum.AutomaticSize.Y, UDim2.new(0, 0, 0, 0)
	scroll.Parent = adminPage; round(scroll, 8); stroke(scroll, Color3.fromRGB(70, 22, 30), 1)

	local listLayout = Instance.new("UIListLayout"); listLayout.Padding = UDim.new(0, 6); listLayout.Parent = scroll
	local pad = Instance.new("UIPadding")
	pad.PaddingTop, pad.PaddingBottom, pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 6), UDim.new(0, 6), UDim.new(0, 6), UDim.new(0, 6)
	pad.Parent = scroll

	local busyRefresh = false
	refreshAdminList = function()
		if busyRefresh or scriptUnloaded then return end
		busyRefresh = true
		statusLbl.Text = "Loading users..."
		statusLbl.TextColor3 = Color3.fromRGB(255, 215, 120)

		local ok, users, err = apiFetchUsers()
		if not ok then
			statusLbl.Text = "Error: " .. tostring(err)
			statusLbl.TextColor3 = Color3.fromRGB(255, 100, 100)
			busyRefresh = false; return
		end

		for _, child in ipairs(scroll:GetChildren()) do
			if child:IsA("Frame") then child:Destroy() end
		end

		for _, info in ipairs(users) do
			local uidStr = tostring(info.userId or "")
			local nameStr = tostring(info.name or "Unknown")
			local banned = (info.banned == true)
			local isCo = (info.coAdmin == true) or (CO_ADMIN_NAMES[nameStr] == true)

			local row = Instance.new("Frame")
			row.Size, row.BackgroundColor3, row.BorderSizePixel = UDim2.new(1, -4, 0, 46), Color3.fromRGB(26, 26, 30), 0
			row.Parent = scroll; round(row, 6)

			local nameLbl = Instance.new("TextLabel")
			nameLbl.Size, nameLbl.Position, nameLbl.BackgroundTransparency = UDim2.new(1, -158, 1, 0), UDim2.fromOffset(8, 0), 1
			nameLbl.TextXAlignment, nameLbl.TextWrapped, nameLbl.Font, nameLbl.TextSize = Enum.TextXAlignment.Left, true, Enum.Font.SourceSansBold, 11
			nameLbl.TextColor3 = banned and Color3.fromRGB(255, 95, 95) or (isCo and Color3.fromRGB(120, 215, 255) or Color3.fromRGB(235, 235, 235))
			nameLbl.Text = string.format("%s (%s)%s%s", nameStr, uidStr, banned and " [BANNED]" or "", isCo and " [CO]" or "")
			nameLbl.Parent = row

			if nameStr ~= ADMIN_NAME then
				local coBtn = Instance.new("TextButton")
				coBtn.Size, coBtn.Position, coBtn.BorderSizePixel = UDim2.fromOffset(74, 26), UDim2.new(1, -152, 0.5, -13), 0
				coBtn.Font, coBtn.TextSize = Enum.Font.SourceSansBold, 10
				coBtn.BackgroundColor3 = isCo and Color3.fromRGB(120, 82, 24) or Color3.fromRGB(32, 74, 128)
				coBtn.TextColor3, coBtn.Text = Color3.new(1, 1, 1), isCo and "Remove Co" or "Co-Admin"
				coBtn.Parent = row; round(coBtn, 6)

				bindClick(coBtn, function()
					local targetCo = not isCo
					task.spawn(function()
						CO_ADMIN_NAMES[nameStr] = targetCo and true or nil
						saveCoAdminsLocal()
						local cOk, _, cErr = apiSetCoAdmin(uidStr, nameStr, targetCo)
						statusLbl.Text = cOk and ((targetCo and "Added Co: " or "Removed Co: ") .. nameStr) or ("Local Co saved: " .. tostring(cErr))
						refreshAdminList()
					end)
				end)

				local banBtn = Instance.new("TextButton")
				banBtn.Size, banBtn.Position, banBtn.BorderSizePixel = UDim2.fromOffset(70, 26), UDim2.new(1, -74, 0.5, -13), 0
				banBtn.Font, banBtn.TextSize = Enum.Font.SourceSansBold, 11
				banBtn.BackgroundColor3 = banned and Color3.fromRGB(28, 110, 56) or Color3.fromRGB(165, 24, 42)
				banBtn.TextColor3, banBtn.Text = Color3.new(1, 1, 1), banned and "Unban" or "Ban"
				banBtn.Parent = row; round(banBtn, 6)

				bindClick(banBtn, function()
					local targetBan = not banned
					task.spawn(function()
						local bOk, _, bErr = apiSetBan(uidStr, targetBan, "Banned via ZEZ ADMIN")
						statusLbl.Text = bOk and ((targetBan and "Banned " or "Unbanned ") .. nameStr) or ("Failed: " .. tostring(bErr))
						refreshAdminList()
					end)
				end)
			end
		end

		statusLbl.Text = string.format("Users: %d", #users)
		statusLbl.TextColor3 = Color3.fromRGB(170, 235, 190)
		busyRefresh = false
	end
	bindClick(refreshBtn, function() task.spawn(refreshAdminList) end)
end

local function disableActiveFeatures()
	for k in pairs(state) do if type(state[k]) == "boolean" then state[k] = false end end
	currentPvpTarget = nil
	local plat = Workspace:FindFirstChild("KingWaterPlatform")
	if plat then plat.CanCollide = false end
end

local function lockAsBanned(reason)
	if isAdmin then return end
	isBannedLocked, isLoggedIn = true, false
	disableActiveFeatures()
	mainFrame.Visible, confirmFrame.Visible, gateFrame.Visible = false, false, false
	banReasonLbl.Text = reason and ("Reason: " .. tostring(reason)) or "Access to ZEZ script has been revoked."
	banFrame.Visible = true
end

local function unlockAfterLogin()
	if isBannedLocked then return end
	isLoggedIn = true
	banFrame.Visible, gateFrame.Visible, mainFrame.Visible, confirmFrame.Visible = false, false, true, false
	refreshTabs(); positionMainNearIcon()
end

bindClick(banCloseBtn, function() banFrame.Visible = false end)

local function attemptLogin()
	if not isAdmin then
		local banned, reason = apiCheckBanned(player.UserId)
		if banned then lockAsBanned(reason); passBox.Text = ""; return end
	end
	local enteredPass = string.lower(string.gsub(passBox.Text or "", "%s+", ""))
	if enteredPass ~= currentPasswordLower then
		gateStatus.Text = "Wrong password! Access denied."; passBox.Text = ""; return
	end
	task.spawn(function() apiRecordUser(player.UserId, player.Name) end)
	writeJsonFile(SESSION_FILE, { userId = player.UserId, name = player.Name, password = currentPasswordLower })
	unlockAfterLogin()
end

task.spawn(function()
	if isAdmin then apiRecordUser(player.UserId, player.Name); unlockAfterLogin(); return end
	local banned, reason = apiCheckBanned(player.UserId)
	if banned then lockAsBanned(reason); return end
	if hasBypass or hasValidSavedSession then apiRecordUser(player.UserId, player.Name); unlockAfterLogin() end
end)

bindClick(gateBtn, attemptLogin)
passBox.FocusLost:Connect(function(enterPressed) if enterPressed and not scriptUnloaded then attemptLogin() end end)

local dragging, moved, dragStart, startPos, lastToggle = false, false, Vector2.zero, zezButton.Position, 0
zezButton.InputBegan:Connect(function(i)
	if not scriptUnloaded and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
		dragging, moved, dragStart, startPos = true, false, Vector2.new(i.Position.X, i.Position.Y), zezButton.Position
	end
end)
trackConn(UserInputService.InputChanged:Connect(function(i)
	if scriptUnloaded or not dragging then return end
	if i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch then
		local d = Vector2.new(i.Position.X, i.Position.Y) - dragStart
		if d.Magnitude > 10 then moved = true end
		local vp = (camera and camera.ViewportSize) or Vector2.new(1280, 720)
		zezButton.Position = UDim2.fromOffset(math.clamp(startPos.X.Offset + d.X, 8, math.max(8, vp.X - ICON_SIZE - 8)), math.clamp(startPos.Y.Offset + d.Y, 8, math.max(8, vp.Y - ICON_SIZE - 8)))
		positionMainNearIcon()
	end
end))
trackConn(UserInputService.InputEnded:Connect(function(i)
	if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
		local wasTap = not moved; dragging = false
		if wasTap and os.clock() - lastToggle > 0.18 then
			lastToggle = os.clock()
			if isBannedLocked then banFrame.Visible = not banFrame.Visible; mainFrame.Visible = false; gateFrame.Visible = false; return end
			if not isLoggedIn then gateFrame.Visible = true; mainFrame.Visible = false; return end
			mainFrame.Visible = not mainFrame.Visible
			if mainFrame.Visible then confirmFrame.Visible = false; refreshTabs(); positionMainNearIcon() end
		end
	end
end))

local waterPlatform = Instance.new("Part")
waterPlatform.Name, waterPlatform.Size, waterPlatform.Anchored, waterPlatform.CanCollide, waterPlatform.Transparency = "KingWaterPlatform", Vector3.new(28, 1, 28), true, false, 1
waterPlatform.Parent = Workspace

trackConn(RunService.Heartbeat:Connect(function()
	if scriptUnloaded then return end
	local now = os.clock()
	if (not isAdmin) and (not isBannedLocked) and isLoggedIn and (now - lastBanCheck >= 15.0) then
		lastBanCheck = now
		task.spawn(function()
			local banned, reason = apiCheckBanned(player.UserId)
			if banned and not scriptUnloaded then lockAsBanned(reason) end
		end)
	end
	if isBannedLocked or not isLoggedIn then return end
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return end
	if state.walkOnWater then
		local waterPart = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Water")
		local waterY = (waterPart and waterPart:IsA("BasePart")) and (waterPart.Position.Y + waterPart.Size.Y * 0.5) or 0
		waterPlatform.CanCollide = root.Position.Y <= waterY + 6
		if waterPlatform.CanCollide then waterPlatform.Position = Vector3.new(root.Position.X, waterY - 0.5, root.Position.Z) end
	else
		waterPlatform.CanCollide = false
	end
end))

local function unloadScript()
	if scriptUnloaded then return end
	scriptUnloaded = true
	disableActiveFeatures()
	for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
	table.clear(connections)
	pcall(function() waterPlatform:Destroy() end)
	pcall(function() screenGui:Destroy() end)
end

makeConfirmBtn("YAS", 0.06, Color3.fromRGB(155, 24, 38), Color3.new(1, 1, 1), unloadScript)
makeConfirmBtn("NO", 0.52, Color3.fromRGB(36, 36, 36), Color3.fromRGB(225, 225, 225), function() confirmFrame.Visible = false; refreshTabs() end)
bindClick(unloadBtn, function() confirmFrame.Visible = true; refreshTabs() end)
