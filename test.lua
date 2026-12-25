--[[--------------------------------------------------------------------
	EspLibrary  --  Player / NPC ESP as a loadable library
	----------------------------------------------------------------------
	Load it once, then drive it from the UI elements of any UI library:

	    local EspLibrary = loadstring(game:HttpGet(".../EspLibrary.lua"))()

	    -- every config value is reachable through a dotted path:
	    EspLibrary:Set("Enabled", true)
	    EspLibrary:Set("Box.High.Color", Color3.fromRGB(255, 0, 0))
	    EspLibrary:Set("Performance.RenderRate", 30)
	    EspLibrary:Unload()

	Full API:

	    EspLibrary:Set(path, value)  -- set any Config value, chainable
	    EspLibrary:Get(path)         -- read any Config value
	    EspLibrary:Apply(table)      -- deep-merge many overrides at once
	    EspLibrary.Config            -- the live config table (read/write)
	    EspLibrary:IsRunning()       -- true while the ESP loop is alive
	    EspLibrary:Unload()          -- stop + destroy everything

	Wiring examples (XK5NG-style elements):

	    espSection:Toggle("ESP", false, function(on)
	        EspLibrary:Set("Enabled", on)
	    end)
	    espSection:Toggle("Boxes", false, function(on)
	        EspLibrary:Set("Box.Enabled", on)
	    end)
	    espSection:Colorpicker("Box color", 1, Color3.fromRGB(255,255,255), function(colors)
	        EspLibrary:Set("Box.High.Color", colors[1])
	    end)
	    espSection:Slider("Render rate", 0, 240, 60, function(v)
	        EspLibrary:Set("Performance.RenderRate", v)
	    end, false, " hz")
	    espSection:Dropdown("Flag types", {"Team","Velocity","Attribute"}, {"Team"}, true, function(list)
	        EspLibrary:Set("Flags.Types", list)
	    end)

	Notes:
	    - The ESP starts DISABLED; the driving UI owns the on/off state.
	    - Changes apply live (style/font refreshes run at Performance.StyleRate).
	    - Set/Get paths mirror the Config table below (e.g. "BoxFill.Rotation").
	    - Fonts cache on disk in Config.Storage.Folder .. "/Fonts".
	    - Console access still works: getgenv().EspLibrary / getgenv().ESPConfig.
--------------------------------------------------------------------]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
local Workspace = game:GetService("Workspace")

local plr = Players.LocalPlayer
local PlayerGui = plr:WaitForChild("PlayerGui")

-- // Unload any previously running copy
if getgenv().CleanupPlayerESP then
	pcall(getgenv().CleanupPlayerESP)
end

--====================================================================
--  DEFAULT CONFIG  --  library defaults; drive it via EspLibrary:Set()
--====================================================================
local DEFAULTS = {
	-- // Master
	Enabled = false, -- master switch (library starts off; your UI toggles it)
	ShowNPCs = false, -- also draw ESP on NPC models

	-- // Box outline
	Box = {
		Enabled = true,
		TeamColor = false, -- tint the box with the player's team color
		High = { Color = Color3.fromRGB(255, 255, 255), Transparency = 0.5 }, -- bright edge / gradient top
		Low = { Color = Color3.fromRGB(0, 0, 0), Transparency = 0.5 }, -- gradient bottom
	},

	-- // Box fill (gradient inside the box)
	BoxFill = {
		Enabled = true,
		Rotation = 90, -- gradient angle in degrees (-180 to 180)
		High = { Color = Color3.fromRGB(255, 255, 255), Transparency = 0.5 },
		Low = { Color = Color3.fromRGB(0, 0, 0), Transparency = 0.5 },
	},

	-- // Box glow (soft glow image behind the box)
	BoxGlow = {
		Enabled = true,
		Gradient = false, -- true = fade High -> Low top to bottom
		High = { Color = Color3.fromRGB(255, 255, 255), Transparency = 0.5 },
		Low = { Color = Color3.fromRGB(0, 0, 0), Transparency = 0.5 },
	},

	-- // Highlight (chams)
	Highlight = {
		Enabled = false,
		FillColor = Color3.fromRGB(255, 255, 255),
		FillTransparency = 0.7,
		OutlineColor = Color3.fromRGB(255, 255, 255),
		OutlineTransparency = 0,
		DepthMode = "AlwaysOnTop", -- "AlwaysOnTop" or "Occluded"
		TeamColor = false, -- outline follows the player's team color
	},

	-- // Healthbar (left side of the box)
	Healthbar = {
		Enabled = true,
		High = Color3.fromRGB(0, 255, 0),
		Mid = Color3.fromRGB(255, 165, 0),
		Low = Color3.fromRGB(255, 0, 0),
		Text = {
			Enabled = true, -- numeric health text beside the bar
			Size = 9,
			Font = "SmallestPixel7", -- any name from the CustomFonts table below
		},
	},

	-- // Text elements
	Name = {
		Enabled = true,
		Color = Color3.fromRGB(255, 255, 255),
		Size = 12,
		Font = "Default",
	},
	Distance = {
		Enabled = true,
		Color = Color3.fromRGB(255, 255, 255),
		Size = 12,
		Font = "Default",
	},
	Weapon = {
		Enabled = false,
		Color = Color3.fromRGB(255, 255, 255),
		Size = 12,
		Font = "Default",
	},
	Flags = { -- right-side info text
		Enabled = false,
		Color = Color3.fromRGB(255, 255, 255),
		Size = 9,
		Font = "SmallestPixel7",
		Types = { "Team" }, -- any mix of: "Team", "Velocity", "Attribute"
		Attributes = { "PlayerMode" }, -- attribute names used by the "Attribute" type
	},

	-- // NPC styling (used when ShowNPCs is on)
	NPC = {
		BoxColor = Color3.fromRGB(255, 170, 0),
		GlowColor = { Color = Color3.fromRGB(255, 170, 0), Transparency = 0.5 },
	},

	-- // Debug (for testing the ESP itself)
	Debug = {
		IncludeSelf = false, -- also draw the ESP on your own character
		HealthOverride = -1, -- fake health % shown on your own box (0-100; -1 = real health)
		ExampleFlags = false, -- show example flag text instead of real data (also force-shows the panel)
		ExampleFlagLines = { -- lines used when ExampleFlags is on (edit freely)
			"Survivors", -- simulates a "Team" flag line
			"245.7", -- simulates a "Velocity" flag line
			"ExampleAttr", -- simulates an "Attribute" flag line
		},
	},

	-- // Performance / optimizations (all live-editable unless noted)
	Performance = {
		RenderRate = 60, -- max ESP refreshes per second; 0 = uncapped (every frame)
		StyleRate = 15, -- style/gradient/font rebuilds per second; 0 = every frame
		TextRate = 20, -- text + healthbar updates per second; 0 = every frame
		MaxDistance = 0, -- studs; hide boxes beyond this distance (0 = unlimited)
		NpcScanInterval = 1, -- seconds between full NPC workspace rescans
		MaxNPCs = 0, -- max NPC boxes tracked at once (0 = unlimited)
		UseCustomFonts = true, -- false = skip disk fonts, use Enum.Font.Code (needs re-execute)
	},

	-- // Storage
	Storage = {
		Folder = "AYO_rust_rewrite", -- own folder created automatically; fonts cached in <Folder>/Fonts
	},
}

-- The library runs on its own copy of the defaults, so re-executing
-- never inherits edits made to a previous instance's config.
local function deepCopy(t)
	local copy = {}
	for k, v in pairs(t) do
		copy[k] = (type(v) == "table") and deepCopy(v) or v
	end
	return copy
end

local Config = deepCopy(DEFAULTS)

-- Restore any missing config keys from the defaults; keeps the render loop
-- safe from partial sections (e.g. a replaced sub-table missing .Enabled).
local function fillDefaults(target, source)
	for key, value in pairs(source) do
		local current = target[key]
		if current == nil then
			target[key] = (type(value) == "table") and deepCopy(value) or value
		elseif type(value) == "table" and type(current) == "table" then
			fillDefaults(current, value)
		end
	end
end
fillDefaults(Config, DEFAULTS)

getgenv().ESPConfig = Config -- console access: getgenv().ESPConfig.Enabled = true

--====================================================================
--  STORAGE / FONTS
--  The script keeps its data in its own folder (Config.Storage.Folder).
--  Downloaded font files are cached in <Folder>/Fonts and reused, so
--  they are only downloaded once. "Default" resolves to ProggyClean
--  when the executor supports custom assets, otherwise Enum.Font.Code.
--  Set Config.Performance.UseCustomFonts = false to skip fonts entirely.
--====================================================================
local FONT_DIR = (Config.Storage and Config.Storage.Folder or "AYO_rust_rewrite") .. "/Fonts"

pcall(function()
	if isfolder and makefolder then
		if not isfolder(Config.Storage.Folder) then
			makefolder(Config.Storage.Folder)
		end
		if not isfolder(FONT_DIR) then
			makefolder(FONT_DIR)
		end
	end
end)

local UseCustomFonts = not (Config.Performance and Config.Performance.UseCustomFonts == false)

local CustomFonts = {
	Tahoma = { url = "https://github.com/k0nkx/UI-Lib-Tuff/raw/refs/heads/main/Windows-XP-Tahoma.ttf" },
	Gotham = { url = "https://github.com/ryanoasis/nerd-fonts/raw/master/patched-fonts/Gotham/Regular/Gotham-Regular.ttf" },
	Ubuntu = { url = "https://github.com/ryanoasis/nerd-fonts/raw/master/patched-fonts/Ubuntu/Regular/Ubuntu-Regular.ttf" },
	Montserrat = { url = "https://github.com/ryanoasis/nerd-fonts/raw/master/patched-fonts/Montserrat/Regular/Montserrat-Regular.ttf" },
	Inter = { url = "https://github.com/rsms/inter/raw/master/docs/font-files/Inter-Regular.otf" },
	Poppins = { url = "https://github.com/google/fonts/raw/main/ofl/poppins/Poppins-Regular.ttf" },
	Roboto = { url = "https://github.com/google/fonts/raw/main/apache/roboto/static/Roboto-Regular.ttf" },
	OpenSans = { url = "https://github.com/google/fonts/raw/main/ofl/opensans/OpenSans%5Bwdth,wght%5D.ttf" },
	Kanit = { url = "https://github.com/google/fonts/raw/main/ofl/kanit/Kanit-Regular.ttf" },
	JetBrainsMono = { url = "https://github.com/JetBrains/JetBrainsMono/raw/master/fonts/ttf/JetBrainsMono-Regular.ttf" },
	FiraCode = { url = "https://github.com/tonsky/FiraCode/raw/master/distr/ttf/FiraCode-Regular.ttf" },
	Inconsolata = { url = "https://github.com/google/fonts/raw/main/ofl/inconsolata/static/Inconsolata-Regular.ttf" },
	SpaceMono = { url = "https://github.com/google/fonts/raw/main/ofl/spacemono/SpaceMono-Regular.ttf" },
	Hack = { url = "https://github.com/source-foundry/Hack/raw/master/build/ttf/Hack-Regular.ttf" },
	BebasNeue = { url = "https://github.com/google/fonts/raw/main/ofl/bebasneue/BebasNeue-Regular.ttf" },
	Oswald = { url = "https://github.com/google/fonts/raw/main/ofl/oswald/static/Oswald-Regular.ttf" },
	ArchivoBlack = { url = "https://github.com/google/fonts/raw/main/ofl/archivoblack/ArchivoBlack-Regular.ttf" },
	Syne = { url = "https://github.com/google/fonts/raw/main/ofl/syne/Syne%5Bwght%5D.ttf" },
	Outfit = { url = "https://github.com/google/fonts/raw/main/ofl/outfit/static/Outfit-Regular.ttf" },
	PlayfairDisplay = { url = "https://github.com/google/fonts/raw/main/ofl/playfairdisplay/static/PlayfairDisplay-Regular.ttf" },
	Lora = { url = "https://github.com/google/fonts/raw/main/ofl/lora/static/Lora-Regular.ttf" },
	Merriweather = { url = "https://github.com/google/fonts/raw/main/ofl/merriweather/static/Merriweather-Regular.ttf" },
	PTSerif = { url = "https://github.com/google/fonts/raw/main/ofl/ptserif/PTSerif-Regular.ttf" },
	LibreBaskerville = { url = "https://github.com/google/fonts/raw/main/ofl/librebaskerville/LibreBaskerville-Regular.ttf" },
	PressStart2P = { url = "https://github.com/google/fonts/raw/main/ofl/pressstart2p/PressStart2P-Regular.ttf" },
	Silkscreen = { url = "https://github.com/google/fonts/raw/main/ofl/silkscreen/Silkscreen-Regular.ttf" },
	PixelifySans = { url = "https://github.com/google/fonts/raw/main/ofl/pixelifysans/PixelifySans%5Bwght%5D.ttf" },
	Lexend = { url = "https://github.com/google/fonts/raw/main/ofl/lexend/static/Lexend-Regular.ttf" },
	SmallestPixel7 = { url = "https://raw.githubusercontent.com/k0nkx/UI-Lib-Tuff/refs/heads/main/fonts/smallest_pixel-7.ttf" },
}

local loadedFonts = {} -- name -> Font
local defaultEspFont = Font.fromEnum(Enum.Font.Code)

if UseCustomFonts then
	pcall(function()
		if not isfolder(Config.Storage.Folder) then
			makefolder(Config.Storage.Folder)
		end
		if not isfolder(FONT_DIR) then
			makefolder(FONT_DIR)
		end
		local id = "ProggyClean"
		if not isfile(FONT_DIR .. "/" .. id) then
			writefile(FONT_DIR .. "/" .. id, game:HttpGet("https://github.com/i77lhm/storage/raw/refs/heads/main/fonts/ProggyClean.ttf"))
		end
		local fontJson = {
			name = id,
			faces = {{
				name = id, weight = 400, style = "Regular",
				assetId = getcustomasset(FONT_DIR .. "/" .. id),
			}},
		}
		writefile(FONT_DIR .. "/" .. id .. ".font", HttpService:JSONEncode(fontJson))
		defaultEspFont = Font.new(getcustomasset(FONT_DIR .. "/" .. id .. ".font"))
	end)
end
loadedFonts["Default"] = defaultEspFont

local function getEspFont(name)
	if not UseCustomFonts then
		return defaultEspFont
	end
	if not name or name == "" then
		name = "Default"
	end
	if loadedFonts[name] then
		return loadedFonts[name]
	end
	local entry = CustomFonts[name]
	if not entry or not entry.url then
		loadedFonts[name] = defaultEspFont
		return defaultEspFont
	end
	local ok, font = pcall(function()
		if not isfolder(Config.Storage.Folder) then
			makefolder(Config.Storage.Folder)
		end
		if not isfolder(FONT_DIR) then
			makefolder(FONT_DIR)
		end
		local rawPath = FONT_DIR .. "/" .. name
		local fontPath = FONT_DIR .. "/" .. name .. ".font"
		if not isfile(rawPath) then
			writefile(rawPath, game:HttpGet(entry.url))
		end
		local fontJson = {
			name = name,
			faces = {{
				name = name, weight = 400, style = "Regular",
				assetId = getcustomasset(rawPath),
			}},
		}
		writefile(fontPath, HttpService:JSONEncode(fontJson))
		return Font.new(getcustomasset(fontPath))
	end)
	if ok and font then
		loadedFonts[name] = font
		return font
	end
	loadedFonts[name] = defaultEspFont
	return defaultEspFont
end

--====================================================================
--  ESP CORE
--====================================================================
local connections = {}
local function track(conn)
	table.insert(connections, conn)
	return conn
end

local ESP_ID = "AYO_rust_rewrite"
local existing = CoreGui:FindFirstChild(ESP_ID)
if existing then
	existing:Destroy()
end
local holder = Instance.new("ScreenGui")
holder.Name = ESP_ID
holder.ResetOnSpawn = false
holder.IgnoreGuiInset = true
holder.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local parented = pcall(function()
	holder.Parent = CoreGui
end)
if not parented or not holder.Parent then
	holder.Parent = PlayerGui
end

local playerESP = {}
local npcESP = {}
local npcCount = 0
local running = true
local playerCharSet = {} -- Character model -> true (rebuilt each frame when needed)

-- { Color, Transparency } entries are optional; fill gaps with fallbacks
local function colorEntry(value, fallback)
	if type(value) == "table" and value.Color then
		return value
	end
	return { Color = fallback or Color3.fromRGB(255, 255, 255), Transparency = 0 }
end

local function createESPDrawing()
	local main = Instance.new("Frame")
	main.Visible = false
	main.AnchorPoint = Vector2.new(0.5, 0)
	main.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	main.BorderSizePixel = 0
	main.Parent = holder

	local boxFillGradient = Instance.new("UIGradient")
	boxFillGradient.Rotation = 90
	boxFillGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0),
	})
	boxFillGradient.Parent = main

	local boxOutline = Instance.new("UIStroke")
	boxOutline.Thickness = 3
	boxOutline.LineJoinMode = Enum.LineJoinMode.Miter
	boxOutline.BorderOffset = UDim.new(0, -1)
	boxOutline.Transparency = 0
	boxOutline.Parent = main

	local boxAccent = Instance.new("UIStroke")
	boxAccent.LineJoinMode = Enum.LineJoinMode.Miter
	boxAccent.Color = Color3.fromRGB(255, 255, 255)
	boxAccent.ZIndex = 2
	boxAccent.Parent = main

	local boxGradient = Instance.new("UIGradient")
	boxGradient.Rotation = 90
	boxGradient.Parent = boxAccent

	local glow = Instance.new("ImageLabel")
	glow.Image = "rbxassetid://18245826428"
	glow.ScaleType = Enum.ScaleType.Slice
	glow.SliceCenter = Rect.new(21, 21, 80, 80)
	glow.ImageTransparency = 0.8
	glow.BackgroundTransparency = 1
	glow.BorderSizePixel = 0
	glow.Size = UDim2.new(1, 45, 1, 45)
	glow.Position = UDim2.fromOffset(-23, -23)
	glow.Parent = main

	local glowGradient = Instance.new("UIGradient")
	glowGradient.Rotation = 90
	glowGradient.Parent = glow

	local left = Instance.new("Frame")
	left.BackgroundTransparency = 1
	left.BorderSizePixel = 0
	left.Size = UDim2.new(0, 0, 1, 4)
	left.Position = UDim2.fromOffset(-4, -2)
	left.ZIndex = 2
	left.Parent = main

	local leftLayout = Instance.new("UIListLayout")
	leftLayout.FillDirection = Enum.FillDirection.Horizontal
	leftLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	leftLayout.Padding = UDim.new(0, 2)
	leftLayout.SortOrder = Enum.SortOrder.LayoutOrder
	leftLayout.Parent = left

	local barHolder = Instance.new("Frame")
	barHolder.BackgroundTransparency = 1
	barHolder.BorderSizePixel = 0
	barHolder.AutomaticSize = Enum.AutomaticSize.X
	barHolder.Size = UDim2.fromScale(0, 1)
	barHolder.Parent = left

	local barLayout = Instance.new("UIListLayout")
	barLayout.FillDirection = Enum.FillDirection.Horizontal
	barLayout.VerticalFlex = Enum.UIFlexAlignment.Fill
	barLayout.Padding = UDim.new(0, 2)
	barLayout.SortOrder = Enum.SortOrder.LayoutOrder
	barLayout.Parent = barHolder

	local healthTextHolder = Instance.new("Frame")
	healthTextHolder.BackgroundTransparency = 1
	healthTextHolder.BorderSizePixel = 0
	healthTextHolder.AutomaticSize = Enum.AutomaticSize.X
	healthTextHolder.Size = UDim2.fromScale(0, 1)
	healthTextHolder.Parent = barHolder

	local healthText = Instance.new("TextLabel")
	healthText.BackgroundTransparency = 1
	healthText.BorderSizePixel = 0
	healthText.FontFace = defaultEspFont
	healthText.TextSize = 12
	healthText.TextColor3 = Color3.fromRGB(0, 255, 0)
	healthText.Text = "100"
	healthText.TextYAlignment = Enum.TextYAlignment.Bottom
	healthText.AutomaticSize = Enum.AutomaticSize.X
	healthText.Size = UDim2.new(0, 0, 0, 0)
	healthText.Position = UDim2.fromOffset(2, 2) -- nudged 2 px down, 2 px right
	healthText.Parent = healthTextHolder

	local healthTextStroke = Instance.new("UIStroke")
	healthTextStroke.LineJoinMode = Enum.LineJoinMode.Miter
	healthTextStroke.Transparency = 0
	healthTextStroke.Parent = healthText

	-- wrapper shields the bar from barHolder's UIListLayout (which would
	-- otherwise override its Position) so it can be nudged manually
	local barWrapper = Instance.new("Frame")
	barWrapper.BackgroundTransparency = 1
	barWrapper.BorderSizePixel = 0
	barWrapper.Size = UDim2.new(0, 4, 1, 0)
	barWrapper.Parent = barHolder

	local healthbar = Instance.new("Frame")
	healthbar.BackgroundTransparency = 0
	healthbar.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	healthbar.BorderSizePixel = 0
	healthbar.Position = UDim2.fromOffset(1, 0) -- nudged 1 px right
	healthbar.Size = UDim2.new(0, 4, 1, 0)
	healthbar.Parent = barWrapper

	local healthbarAccent = Instance.new("Frame")
	healthbarAccent.ClipsDescendants = true
	healthbarAccent.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	healthbarAccent.BorderSizePixel = 0
	healthbarAccent.Position = UDim2.fromOffset(1, 1)
	healthbarAccent.Size = UDim2.new(1, -2, 1, -2)
	healthbarAccent.Parent = healthbar

	local healthbarGradient = Instance.new("UIGradient")
	healthbarGradient.Rotation = 90
	healthbarGradient.Parent = healthbarAccent

	local healthbarFade = Instance.new("Frame")
	healthbarFade.ClipsDescendants = true
	healthbarFade.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	healthbarFade.BorderSizePixel = 0
	healthbarFade.Position = UDim2.fromOffset(1, 1)
	healthbarFade.Size = UDim2.new(1, -2, 0, 0)
	healthbarFade.ZIndex = 2
	healthbarFade.Parent = healthbar

	local right = Instance.new("Frame")
	right.BackgroundTransparency = 1
	right.BorderSizePixel = 0
	right.Size = UDim2.new(0, 0, 1, 4)
	right.Position = UDim2.new(1, 4, 0, -2)
	right.ZIndex = 2
	right.Parent = main

	local rightLayout = Instance.new("UIListLayout")
	rightLayout.FillDirection = Enum.FillDirection.Horizontal
	rightLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rightLayout.Padding = UDim.new(0, 2)
	rightLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rightLayout.Parent = right

	local flagsLabel = Instance.new("TextLabel")
	flagsLabel.BackgroundTransparency = 1
	flagsLabel.BorderSizePixel = 0
	flagsLabel.FontFace = defaultEspFont
	flagsLabel.TextSize = 12
	flagsLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	flagsLabel.Text = ""
	flagsLabel.TextXAlignment = Enum.TextXAlignment.Left
	flagsLabel.TextYAlignment = Enum.TextYAlignment.Top
	flagsLabel.TextWrapped = false
	flagsLabel.RichText = false
	flagsLabel.AutomaticSize = Enum.AutomaticSize.XY
	flagsLabel.Size = UDim2.fromScale(0, 0)
	flagsLabel.Parent = right

	local flagsStroke = Instance.new("UIStroke")
	flagsStroke.LineJoinMode = Enum.LineJoinMode.Miter
	flagsStroke.Transparency = 0
	flagsStroke.Parent = flagsLabel

	local top = Instance.new("Frame")
	top.BackgroundTransparency = 1
	top.BorderSizePixel = 0
	top.AutomaticSize = Enum.AutomaticSize.Y
	top.Size = UDim2.new(1, 4, 0, 0)
	top.Position = UDim2.fromOffset(-2, -4)
	top.AnchorPoint = Vector2.new(0, 1)
	top.ZIndex = 2
	top.Parent = main

	local topLayout = Instance.new("UIListLayout")
	topLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	topLayout.SortOrder = Enum.SortOrder.LayoutOrder
	topLayout.Parent = top

	local nameLabel = Instance.new("TextLabel")
	nameLabel.BackgroundTransparency = 1
	nameLabel.BorderSizePixel = 0
	nameLabel.FontFace = defaultEspFont
	nameLabel.TextSize = 12
	nameLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	nameLabel.Text = "Player"
	nameLabel.AutomaticSize = Enum.AutomaticSize.Y
	nameLabel.Size = UDim2.fromScale(1, 0)
	nameLabel.Parent = top

	local nameStroke = Instance.new("UIStroke")
	nameStroke.LineJoinMode = Enum.LineJoinMode.Miter
	nameStroke.Transparency = 0
	nameStroke.Parent = nameLabel

	local bottom = Instance.new("Frame")
	bottom.BackgroundTransparency = 1
	bottom.BorderSizePixel = 0
	bottom.AutomaticSize = Enum.AutomaticSize.Y
	bottom.Size = UDim2.new(1, 4, 0, 0)
	bottom.Position = UDim2.new(0, -2, 1, 4)
	bottom.ZIndex = 2
	bottom.Parent = main

	local bottomLayout = Instance.new("UIListLayout")
	bottomLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	bottomLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	bottomLayout.Padding = UDim.new(0, 1)
	bottomLayout.SortOrder = Enum.SortOrder.LayoutOrder
	bottomLayout.Parent = bottom

	local distanceLabel = Instance.new("TextLabel")
	distanceLabel.BackgroundTransparency = 1
	distanceLabel.BorderSizePixel = 0
	distanceLabel.FontFace = defaultEspFont
	distanceLabel.TextSize = 12
	distanceLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	distanceLabel.Text = "0m"
	distanceLabel.AutomaticSize = Enum.AutomaticSize.Y
	distanceLabel.Size = UDim2.fromScale(1, 0)
	distanceLabel.Parent = bottom

	local distanceStroke = Instance.new("UIStroke")
	distanceStroke.LineJoinMode = Enum.LineJoinMode.Miter
	distanceStroke.Transparency = 0
	distanceStroke.Parent = distanceLabel

	local weaponLabel = Instance.new("TextLabel")
	weaponLabel.BackgroundTransparency = 1
	weaponLabel.BorderSizePixel = 0
	weaponLabel.FontFace = defaultEspFont
	weaponLabel.TextSize = 12
	weaponLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	weaponLabel.Text = "none"
	weaponLabel.AutomaticSize = Enum.AutomaticSize.Y
	weaponLabel.Size = UDim2.fromScale(1, 0)
	weaponLabel.Parent = bottom

	local weaponStroke = Instance.new("UIStroke")
	weaponStroke.LineJoinMode = Enum.LineJoinMode.Miter
	weaponStroke.Transparency = 0
	weaponStroke.Parent = weaponLabel

	return {
		Main = main,
		BoxFillGradient = boxFillGradient,
		BoxOutline = boxOutline,
		BoxAccent = boxAccent,
		BoxGradient = boxGradient,
		Glow = glow,
		GlowGradient = glowGradient,
		Healthbar = healthbar,
		HealthbarAccent = healthbarAccent,
		HealthbarFade = healthbarFade,
		HealthbarGradient = healthbarGradient,
		HealthText = healthText,
		Name = nameLabel,
		Flags = flagsLabel,
		Distance = distanceLabel,
		Weapon = weaponLabel,
	}
end

local function applyEspFontsToDraw(draw)
	if not draw then
		return
	end
	-- Only touch elements that are actually enabled
	pcall(function()
		if Config.Name.Enabled then
			draw.Name.FontFace = getEspFont(Config.Name.Font)
			draw.Name.TextSize = Config.Name.Size or 12
		end
		if Config.Distance.Enabled then
			draw.Distance.FontFace = getEspFont(Config.Distance.Font)
			draw.Distance.TextSize = Config.Distance.Size or 12
		end
		if Config.Weapon.Enabled then
			draw.Weapon.FontFace = getEspFont(Config.Weapon.Font)
			draw.Weapon.TextSize = Config.Weapon.Size or 12
		end
		if Config.Flags.Enabled then
			draw.Flags.FontFace = getEspFont(Config.Flags.Font)
			draw.Flags.TextSize = Config.Flags.Size or 12
		end
		if Config.Healthbar.Text.Enabled then
			draw.HealthText.FontFace = getEspFont(Config.Healthbar.Text.Font)
			draw.HealthText.TextSize = Config.Healthbar.Text.Size or 12
		end
	end)
end

local function applyStyle(draw, player)
	-- Each section is only rebuilt while its feature is actually enabled
	if Config.BoxFill.Enabled then
		local highFill = colorEntry(Config.BoxFill.High)
		local lowFill = colorEntry(Config.BoxFill.Low)
		draw.BoxFillGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, highFill.Color),
			ColorSequenceKeypoint.new(1, lowFill.Color),
		})
		draw.BoxFillGradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1 - (highFill.Transparency or 0)),
			NumberSequenceKeypoint.new(1, 1 - (lowFill.Transparency or 0)),
		})
		draw.BoxFillGradient.Rotation = Config.BoxFill.Rotation or 90
	end

	if Config.Box.Enabled then
		if Config.Box.TeamColor then
			local teamCol = Color3.fromRGB(100, 180, 255)
			if player and player.Team and player.TeamColor then
				teamCol = player.TeamColor.Color
			end
			draw.BoxGradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, teamCol),
				ColorSequenceKeypoint.new(1, teamCol),
			})
			draw.BoxAccent.Color = teamCol
		else
			local highBox = colorEntry(Config.Box.High)
			local lowBox = colorEntry(Config.Box.Low)
			draw.BoxGradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, highBox.Color),
				ColorSequenceKeypoint.new(1, lowBox.Color),
			})
			draw.BoxAccent.Color = highBox.Color
		end
	end

	if Config.BoxGlow.Enabled then
		local highGlow = colorEntry(Config.BoxGlow.High)
		local lowGlow = colorEntry(Config.BoxGlow.Low)
		if Config.BoxGlow.Gradient then
			draw.GlowGradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, highGlow.Color),
				ColorSequenceKeypoint.new(1, lowGlow.Color),
			})
			draw.GlowGradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1 - (highGlow.Transparency or 0)),
				NumberSequenceKeypoint.new(1, 1 - (lowGlow.Transparency or 0)),
			})
		else
			local c, t = highGlow.Color, 1 - (highGlow.Transparency or 0)
			draw.GlowGradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, c),
				ColorSequenceKeypoint.new(1, c),
			})
			draw.GlowGradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, t),
				NumberSequenceKeypoint.new(1, t),
			})
		end
	end

	if Config.Healthbar.Enabled then
		local highH = Config.Healthbar.High or Color3.fromRGB(0, 255, 0)
		local midH = Config.Healthbar.Mid or Color3.fromRGB(255, 165, 0)
		local lowH = Config.Healthbar.Low or Color3.fromRGB(255, 0, 0)
		draw.HealthbarGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, highH),
			ColorSequenceKeypoint.new(0.5, midH),
			ColorSequenceKeypoint.new(1, lowH),
		})
	end

	if Config.Name.Enabled then
		draw.Name.TextColor3 = Config.Name.Color or Color3.fromRGB(255, 255, 255)
	end
	if Config.Distance.Enabled then
		draw.Distance.TextColor3 = Config.Distance.Color or Color3.fromRGB(255, 255, 255)
	end
	if Config.Weapon.Enabled then
		draw.Weapon.TextColor3 = Config.Weapon.Color or Color3.fromRGB(255, 255, 255)
	end
	if Config.Flags.Enabled then
		draw.Flags.TextColor3 = Config.Flags.Color or Color3.fromRGB(255, 255, 255)
	end
end

local function applyNPCStyle(draw)
	-- Base style from normal ESP (fill + text colors), never team color
	applyStyle(draw, nil)

	local boxCol = Config.NPC.BoxColor or Color3.fromRGB(255, 170, 0)
	local glowCol = colorEntry(Config.NPC.GlowColor, Color3.fromRGB(255, 170, 0))

	if Config.Box.Enabled then
		draw.BoxGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, boxCol),
			ColorSequenceKeypoint.new(1, boxCol),
		})
		draw.BoxAccent.Color = boxCol
	end

	if Config.BoxGlow.Enabled then
		local t = 1 - (glowCol.Transparency or 0)
		draw.GlowGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, glowCol.Color),
			ColorSequenceKeypoint.new(1, glowCol.Color),
		})
		draw.GlowGradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, t),
			NumberSequenceKeypoint.new(1, t),
		})
	end
end

local function applyVisibility(draw)
	local boxOn = Config.Box.Enabled == true
	draw.BoxOutline.Enabled = boxOn
	draw.BoxAccent.Enabled = boxOn
	draw.Main.BackgroundTransparency = Config.BoxFill.Enabled and 0 or 1
	draw.Glow.Visible = Config.BoxGlow.Enabled == true
	draw.Healthbar.Visible = Config.Healthbar.Enabled == true
	draw.HealthText.Visible = Config.Healthbar.Text.Enabled == true
	draw.Name.Visible = Config.Name.Enabled == true
	draw.Distance.Visible = Config.Distance.Enabled == true
	draw.Weapon.Visible = Config.Weapon.Enabled == true
	draw.Flags.Visible = Config.Flags.Enabled == true or Config.Debug.ExampleFlags == true
end

local function boxSolve(hrp, cam)
	if not hrp or not cam then
		return nil
	end
	local up, pos = hrp.CFrame.UpVector, hrp.Position
	local topWorld = pos + (up * 1.8) + cam.CFrame.UpVector
	local bottomWorld = pos - (up * 2.5) - cam.CFrame.UpVector
	local distance = (pos - cam.CFrame.Position).Magnitude
	local shownDistance = math.floor(distance)
	local top, topOnScreen = cam:WorldToViewportPoint(topWorld)
	local bottom, bottomOnScreen = cam:WorldToViewportPoint(bottomWorld)
	if not topOnScreen and not bottomOnScreen then
		return nil
	end
	local topV, bottomV = Vector2.new(top.X, top.Y), Vector2.new(bottom.X, bottom.Y)
	local width = math.max(math.floor(math.abs(topV.X - bottomV.X)), 9)
	local height = math.max(math.floor(math.max(math.abs(bottomV.Y - topV.Y), width / 2)), 12)
	local boxSize = Vector2.new(math.floor(math.max(height / 1.5, width)), height)
	local boxPos = Vector2.new(
		math.floor(topV.X * 0.5 + bottomV.X * 0.5 - boxSize.X * 0.5),
		math.floor(math.min(topV.Y, bottomV.Y))
	)
	return boxSize, boxPos, shownDistance
end

local function getWeapon(character)
	local tool = character:FindFirstChildOfClass("Tool")
	return tool and tool.Name or "none"
end

-- Render-distance culling is inlined in the update loops: the camera and
-- max distance are read once per frame and passed down (no per-player lookups).

-- Cached flag attribute values (updated via GetAttributeChangedSignal)
-- Supports multi-select: attrNames is a sorted list of attribute names
local flagAttrCache = {} -- [player] = { key, attrNames, value, conns = {}, character }

-- Per-player velocity tracker (position-delta + rolling average).
-- AssemblyLinearVelocity on other players often stalls; delta from replicated
-- position is more reliable. A short sample ring + heavy EMA stops flag flicker.
local velocityCache = {} -- [player] = { lastPos, lastTime, smoothMag, samples, sampleIdx, sampleCount, character }
local VELOCITY_SAMPLE_COUNT = 12 -- sample ring size; higher = smoother, slower reaction

local function clearVelocityCache(player)
	velocityCache[player] = nil
end

local function pushVelocitySample(cache, mag)
	local idx = cache.sampleIdx
	cache.samples[idx] = mag
	cache.sampleIdx = (idx % VELOCITY_SAMPLE_COUNT) + 1
	if cache.sampleCount < VELOCITY_SAMPLE_COUNT then
		cache.sampleCount = cache.sampleCount + 1
	end
	local sum = 0
	for i = 1, cache.sampleCount do
		sum = sum + cache.samples[i]
	end
	return sum / cache.sampleCount
end

local function getVelocityMagnitude(player, character, hrp)
	if not player or not character or not hrp then
		return 0
	end
	local now = os.clock()
	local pos = hrp.Position
	local cache = velocityCache[player]

	-- Reset tracker on respawn / new character
	if not cache or cache.character ~= character then
		local vel = hrp.AssemblyLinearVelocity
		local seed = vel.Magnitude
		local samples = table.create(VELOCITY_SAMPLE_COUNT, 0)
		samples[1] = seed
		velocityCache[player] = {
			lastPos = pos,
			lastTime = now,
			smoothMag = seed,
			samples = samples,
			sampleIdx = 2,
			sampleCount = 1,
			character = character,
		}
		return seed
	end

	local dt = now - cache.lastTime
	if dt > 0.001 and dt < 1.5 then
		local delta = (pos - cache.lastPos).Magnitude
		local rawMag = delta / dt
		-- reject extreme spikes (teleports / lag spikes)
		if rawMag > 500 then
			rawMag = cache.smoothMag
		end
		local avg = pushVelocitySample(cache, rawMag)
		-- heavy EMA on top of the rolling average (slow follow = stable display)
		local alpha = math.clamp(dt * 4, 0.05, 0.25)
		cache.smoothMag = cache.smoothMag + (avg - cache.smoothMag) * alpha
		cache.lastPos = pos
		cache.lastTime = now
	elseif dt >= 1.5 then
		-- long gap (respawn lag / stream out) — reseat without carrying stale speed
		cache.lastPos = pos
		cache.lastTime = now
		cache.smoothMag = 0
		for i = 1, VELOCITY_SAMPLE_COUNT do
			cache.samples[i] = 0
		end
		cache.sampleIdx = 1
		cache.sampleCount = 0
	end

	-- Prefer delta speed; if near zero but physics reports movement, blend in lightly
	local physicsMag = hrp.AssemblyLinearVelocity.Magnitude
	if cache.smoothMag < 0.5 and physicsMag > cache.smoothMag then
		cache.smoothMag = cache.smoothMag + (physicsMag - cache.smoothMag) * 0.2
	end

	return cache.smoothMag
end

local function clearFlagAttrCache(player)
	local cache = flagAttrCache[player]
	if not cache then
		return
	end
	if cache.conns then
		for _, conn in ipairs(cache.conns) do
			pcall(function()
				if conn.Connected then
					conn:Disconnect()
				end
			end)
		end
	end
	flagAttrCache[player] = nil
end

local function normalizeAttrSelection(raw)
	local list = {}
	if type(raw) == "table" then
		if raw[1] ~= nil then
			for _, v in ipairs(raw) do
				if type(v) == "string" and v ~= "" and not string.find(v, "none found", 1, true) then
					table.insert(list, v)
				end
			end
		else
			for k, v in pairs(raw) do
				if v and type(k) == "string" and k ~= "" and not string.find(k, "none found", 1, true) then
					table.insert(list, k)
				end
			end
			table.sort(list)
		end
	elseif type(raw) == "string" and raw ~= "" and not string.find(raw, "none found", 1, true) then
		table.insert(list, raw)
	end
	return list
end

local function readAttributeValue(player, character, attrName)
	local value = player:GetAttribute(attrName)
	if value == nil and character then
		value = character:GetAttribute(attrName)
	end
	if value == nil then
		local pm = Workspace:FindFirstChild("PlayerMode")
			or Workspace:FindFirstChild("Playermode")
			or Workspace:FindFirstChild("playerMode")
		if pm then
			value = pm:GetAttribute(attrName)
			if value == nil then
				for _, desc in ipairs(pm:GetDescendants()) do
					value = desc:GetAttribute(attrName)
					if value ~= nil then
						break
					end
				end
			end
		end
	end
	return value ~= nil and tostring(value) or ""
end

local function formatAttrList(player, character, attrNames)
	local lines = {}
	for _, attrName in ipairs(attrNames) do
		local value = readAttributeValue(player, character, attrName)
		if value ~= "" then
			table.insert(lines, value)
		end
	end
	return table.concat(lines, "\n")
end

local function ensureFlagAttrCache(player, character, attrNames)
	local key = table.concat(attrNames, "\0")
	local cache = flagAttrCache[player]
	if cache and cache.key == key and cache.character == character then
		return cache.value
	end
	clearFlagAttrCache(player)

	local value = formatAttrList(player, character, attrNames)
	local conns = {}
	local function refresh()
		local c = flagAttrCache[player]
		if c and c.key == key then
			c.value = formatAttrList(player, player.Character, attrNames)
		end
	end

	for _, attrName in ipairs(attrNames) do
		table.insert(conns, player:GetAttributeChangedSignal(attrName):Connect(refresh))
		if character then
			table.insert(conns, character:GetAttributeChangedSignal(attrName):Connect(refresh))
		end
	end
	table.insert(conns, player.CharacterAdded:Connect(function(newChar)
		local c = flagAttrCache[player]
		if not c or c.key ~= key then
			return
		end
		for _, attrName in ipairs(attrNames) do
			table.insert(c.conns, newChar:GetAttributeChangedSignal(attrName):Connect(refresh))
		end
		c.character = newChar
		c.value = formatAttrList(player, newChar, attrNames)
	end))

	flagAttrCache[player] = {
		key = key,
		attrNames = attrNames,
		value = value,
		conns = conns,
		character = character,
	}
	return value
end

local function normalizeFlagTypes(raw)
	local list = {}
	local seen = {}
	local function add(name)
		if type(name) == "string" and name ~= "" and not seen[name] then
			seen[name] = true
			table.insert(list, name)
		end
	end
	if type(raw) == "table" then
		if raw[1] ~= nil then
			for _, v in ipairs(raw) do
				add(v)
			end
		else
			-- may also be stored as { Team = true, Velocity = true }
			for k, v in pairs(raw) do
				if v then
					add(k)
				end
			end
		end
	elseif type(raw) == "string" then
		add(raw)
	end
	if #list == 0 then
		table.insert(list, "Team")
	end
	return list
end

local function getFlags(player, character)
	local types = normalizeFlagTypes(Config.Flags.Types)
	local lines = {}

	for _, flagType in ipairs(types) do
		if flagType == "Team" then
			local teamName = player.Team and player.Team.Name or ""
			if teamName ~= "" then
				table.insert(lines, teamName)
			end
		elseif flagType == "Velocity" then
			local hrp = character and character:FindFirstChild("HumanoidRootPart")
			if hrp then
				local mag = getVelocityMagnitude(player, character, hrp)
				table.insert(lines, string.format("%.1f", mag))
			else
				clearVelocityCache(player)
				table.insert(lines, "0")
			end
		elseif flagType == "Attribute" then
			local attrNames = normalizeAttrSelection(Config.Flags.Attributes)
			if #attrNames > 0 then
				local attrText = ensureFlagAttrCache(player, character, attrNames)
				if attrText and attrText ~= "" then
					for line in string.gmatch(attrText, "[^\n]+") do
						table.insert(lines, line)
					end
				end
			end
		end
	end

	return table.concat(lines, "\n")
end

-- Example flag text for debugging the flags display (Config.Debug.ExampleFlags)
local function getExampleFlagText()
	local lines = {}
	local cfg = Config.Debug and Config.Debug.ExampleFlagLines
	if type(cfg) == "table" then
		for _, v in ipairs(cfg) do
			if type(v) == "string" then
				table.insert(lines, v)
			end
		end
	end
	if #lines == 0 then
		lines = { "Survivors", "245.7", "ExampleAttr" }
	end
	return table.concat(lines, "\n")
end

local function destroyHighlight(data)
	if data and data.Highlight then
		pcall(function()
			data.Highlight:Destroy()
		end)
		data.Highlight = nil
	end
end

local function updateHighlight(player, data, character, overrideColor)
	if not Config.Enabled or not Config.Highlight.Enabled or not character then
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end

	local hl = data.Highlight
	if not hl or not hl.Parent then
		hl = Instance.new("Highlight")
		hl.Name = "AYO_rust_rewrite_Highlight"
		hl.Parent = holder
		data.Highlight = hl
		data.HLCache = nil -- fresh instance: force a full style apply
	end

	hl.Enabled = true

	local depth = Config.Highlight.DepthMode == "Occluded"
		and Enum.HighlightDepthMode.Occluded
		or Enum.HighlightDepthMode.AlwaysOnTop
	local fill = overrideColor or Config.Highlight.FillColor or Color3.fromRGB(255, 255, 255)
	local outline = overrideColor or Config.Highlight.OutlineColor or Color3.fromRGB(255, 255, 255)
	if not overrideColor and Config.Highlight.TeamColor and player and player.Team and player.TeamColor then
		outline = player.TeamColor.Color
	end
	local fillT = Config.Highlight.FillTransparency
	local outlineT = Config.Highlight.OutlineTransparency
	if type(fillT) ~= "number" then
		fillT = 0.7
	end
	if type(outlineT) ~= "number" then
		outlineT = 0
	end

	-- Only rewrite properties when something actually changed
	local cache = data.HLCache
	if cache
		and cache.Adornee == character
		and cache.Fill == fill
		and cache.Outline == outline
		and cache.FillT == fillT
		and cache.OutlineT == outlineT
		and cache.Depth == depth
	then
		return
	end

	hl.Adornee = character
	hl.DepthMode = depth
	hl.FillColor = fill
	hl.OutlineColor = outline
	hl.FillTransparency = math.clamp(fillT, 0, 1)
	hl.OutlineTransparency = math.clamp(outlineT, 0, 1)
	data.HLCache = {
		Adornee = character,
		Fill = fill,
		Outline = outline,
		FillT = fillT,
		OutlineT = outlineT,
		Depth = depth,
	}
end

local function removeESP(player)
	clearFlagAttrCache(player)
	clearVelocityCache(player)
	local data = playerESP[player]
	if data then
		destroyHighlight(data)
		if data.Draw and data.Draw.Main then
			data.Draw.Main:Destroy()
		end
		playerESP[player] = nil
	end
end

local function addESP(player)
	if playerESP[player] then
		return
	end
	if player == plr and not Config.Debug.IncludeSelf then
		return
	end
	local draw = createESPDrawing()
	applyEspFontsToDraw(draw)
	playerESP[player] = {
		Draw = draw,
		Player = player,
		Highlight = nil,
		StyleStale = true, -- force full style/text paint on first show
		TextStale = true,
	}
end

local function updatePlayer(player, data, doStyle, doText, cam, camPos, maxDistance, boxNeeded, visSig, fontSig)
	local draw = data.Draw
	local character = player.Character
	if not character then
		clearVelocityCache(player)
		data.HRP = nil
		data.Humanoid = nil
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end

	-- Cached character references: validated with a cheap .Parent check and
	-- only re-resolved through FindFirstChild when they actually detached.
	local hrp = data.HRP
	if not hrp or hrp.Parent ~= character then
		hrp = character:FindFirstChild("HumanoidRootPart")
		data.HRP = hrp
	end
	local humanoid = data.Humanoid
	if not humanoid or humanoid.Parent ~= character then
		humanoid = character:FindFirstChildOfClass("Humanoid")
		data.Humanoid = humanoid
	end
	if not hrp or not humanoid or humanoid.Health <= 0 then
		-- Keep velocity tracker if HRP is just missing briefly; clear only when dead/gone
		if not character.Parent or (humanoid and humanoid.Health <= 0) then
			clearVelocityCache(player)
		end
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end

	-- Render distance cull (cheap check before any projection math)
	if maxDistance > 0 and camPos and (hrp.Position - camPos).Magnitude > maxDistance then
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end

	-- Skip ALL box math when no box-based feature is enabled
	-- (e.g. highlight-only mode needs no screen projection at all)
	if not boxNeeded then
		draw.Main.Visible = false
		if doStyle or data.StyleStale then
			if Config.Highlight.Enabled then
				updateHighlight(player, data, character)
			elseif data.Highlight then
				data.Highlight.Enabled = false
			end
			data.StyleStale = false
		end
		return
	end
	local size, pos, distance = boxSolve(hrp, cam)
	if not size then
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end
	if doStyle or data.StyleStale then
		applyStyle(draw, player)
		-- Visibility/fonts are only rewritten when their settings actually change
		if data.VisSig ~= visSig then
			applyVisibility(draw)
			data.VisSig = visSig
		end
		if data.FontSig ~= fontSig then
			applyEspFontsToDraw(draw)
			data.FontSig = fontSig
		end
		updateHighlight(player, data, character)
		data.StyleStale = false
	end
	draw.Main.Visible = true
	draw.Main.Position = UDim2.fromOffset(pos.X + size.X * 0.5, pos.Y)
	draw.Main.Size = UDim2.fromOffset(size.X, size.Y)
	if doText or data.TextStale then
		-- Only compute/update what is enabled; identical values are not written
		-- back to the instances (every text write forces a GUI layout pass).
		if Config.Name.Enabled and data.LastName ~= player.Name then
			data.LastName = player.Name
			draw.Name.Text = player.Name
		end
		if Config.Distance.Enabled and data.LastDist ~= distance then
			data.LastDist = distance
			draw.Distance.Text = tostring(distance) .. "m"
		end
		if Config.Weapon.Enabled then
			local weapon = getWeapon(character)
			if data.LastWeapon ~= weapon then
				data.LastWeapon = weapon
				draw.Weapon.Text = weapon
			end
		end
		if Config.Flags.Enabled then
			local flagText
			if Config.Debug.ExampleFlags then
				flagText = getExampleFlagText()
			else
				flagText = getFlags(player, character)
			end
			if data.LastFlags ~= flagText then
				data.LastFlags = flagText
				draw.Flags.Text = flagText
			end
		end

		if Config.Healthbar.Enabled or Config.Healthbar.Text.Enabled then
			-- Debug override: fake health % on your own box (Config.Debug.HealthOverride)
			local ratio
			local shownHealth
			local healthOverride = tonumber(Config.Debug.HealthOverride) or -1
			if player == plr and healthOverride >= 0 then
				ratio = math.clamp(healthOverride / 100, 0, 1)
				shownHealth = healthOverride
			else
				local maxHealth = math.max(humanoid.MaxHealth, 1)
				ratio = math.clamp(humanoid.Health / maxHealth, 0, 1)
				shownHealth = humanoid.Health
			end
			local ratioChanged = data.LastRatio ~= ratio
			if ratioChanged then
				data.LastRatio = ratio
			end
			if Config.Healthbar.Enabled and ratioChanged then
				draw.HealthbarFade.Size = UDim2.new(1, -2, 1 - math.max(ratio, 0.01), 0)
			end
			if Config.Healthbar.Text.Enabled then
				local textBoundsY = draw.HealthText.TextBounds.Y
				if textBoundsY < 1 then
					textBoundsY = draw.HealthText.TextSize
				end
				-- Health text containment: its bottom rides the top of the colored fill
				-- (+2 px down nudge from the Position), clamped inside the bar.
				-- Endpoint tuning: 3 px higher at 100% health, 3 px lower at 0-1% health.
				local barH = math.max(draw.Healthbar.AbsoluteSize.Y, textBoundsY + 2)
				local textY = math.clamp((1 - ratio) * barH, textBoundsY - 3, barH + 1)
				draw.HealthText.Size = UDim2.new(0, 0, 0, textY)
				local healthText = tostring(math.floor(shownHealth + 0.5))
				if data.LastHealthText ~= healthText then
					data.LastHealthText = healthText
					draw.HealthText.Text = healthText
				end
				if ratioChanged then
					local highH = Config.Healthbar.High or Color3.fromRGB(0, 255, 0)
					local midH = Config.Healthbar.Mid or Color3.fromRGB(255, 165, 0)
					local lowH = Config.Healthbar.Low or Color3.fromRGB(255, 0, 0)
					draw.HealthText.TextColor3 = lowH:Lerp(midH, ratio):Lerp(highH, ratio)
				end
			end
		end
		data.TextStale = false
	end
end

local function rebuildPlayerCharSet()
	table.clear(playerCharSet)
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			playerCharSet[p.Character] = true
		end
	end
end

local function belongsToPlayer(model)
	if not model then
		return false
	end
	-- Direct player character
	local ok, player = pcall(function()
		return Players:GetPlayerFromCharacter(model)
	end)
	if ok and player then
		return true
	end
	if playerCharSet[model] then
		return true
	end
	-- Nested under a player character (accessories, fake humanoids, etc.)
	local current = model.Parent
	while current and current ~= Workspace and current ~= game do
		if current:IsA("Model") then
			if playerCharSet[current] then
				return true
			end
			local ok2, plr2 = pcall(function()
				return Players:GetPlayerFromCharacter(current)
			end)
			if ok2 and plr2 then
				return true
			end
		end
		current = current.Parent
	end
	return false
end

local function isNpcModel(model)
	if not model or not model:IsA("Model") or not model.Parent then
		return false
	end
	if belongsToPlayer(model) then
		return false
	end
	-- Only top-level-ish character models: must have Humanoid as direct child
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Parent ~= model then
		return false
	end
	if humanoid.Health <= 0 then
		return false
	end
	local hrp = model:FindFirstChild("HumanoidRootPart")
		or model:FindFirstChild("Torso")
		or model.PrimaryPart
	if not hrp or hrp.Parent ~= model then
		return false
	end
	return true
end

local function removeNPCESP(model)
	local data = npcESP[model]
	if data then
		npcCount = npcCount - 1
		destroyHighlight(data)
		if data.Draw and data.Draw.Main then
			data.Draw.Main:Destroy()
		end
		npcESP[model] = nil
	end
end

local function addNPCESP(model)
	if not model or npcESP[model] then
		return
	end
	if not isNpcModel(model) then
		return
	end
	-- Cap tracked NPCs (0 = unlimited)
	local maxNpcs = tonumber(Config.Performance.MaxNPCs) or 0
	if maxNpcs > 0 and npcCount >= maxNpcs then
		return
	end
	local draw = createESPDrawing()
	applyEspFontsToDraw(draw)
	npcESP[model] = {
		Draw = draw,
		Model = model,
		Highlight = nil,
		IsNPC = true,
		StyleStale = true,
		TextStale = true,
	}
	npcCount = npcCount + 1
end

local function updateNPC(model, data, doStyle, doText, cam, camPos, maxDistance, boxNeeded, visSig, fontSig)
	local draw = data.Draw
	if not Config.ShowNPCs then
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end
	if not model or not model.Parent or belongsToPlayer(model) or not isNpcModel(model) then
		if model and belongsToPlayer(model) then
			-- was a false positive; drop it
			removeNPCESP(model)
			return
		end
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end

	-- Cached model references (validated with a cheap .Parent check)
	local hrp = data.HRP
	if not hrp or hrp.Parent ~= model then
		hrp = model:FindFirstChild("HumanoidRootPart")
			or model:FindFirstChild("Torso")
			or model.PrimaryPart
		data.HRP = hrp
	end
	local humanoid = data.Humanoid
	if not humanoid or humanoid.Parent ~= model then
		humanoid = model:FindFirstChildOfClass("Humanoid")
		data.Humanoid = humanoid
	end
	if not hrp or not humanoid or humanoid.Health <= 0 then
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end

	-- Render distance cull (cheap check before any projection math)
	if maxDistance > 0 and camPos and (hrp.Position - camPos).Magnitude > maxDistance then
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end

	-- Skip ALL box math when no box-based feature is enabled
	if not boxNeeded then
		draw.Main.Visible = false
		if doStyle or data.StyleStale then
			if Config.Highlight.Enabled then
				updateHighlight(nil, data, model, Config.NPC.BoxColor)
			elseif data.Highlight then
				data.Highlight.Enabled = false
			end
			data.StyleStale = false
		end
		return
	end
	local size, pos, distance = boxSolve(hrp, cam)
	if not size then
		draw.Main.Visible = false
		if data.Highlight then
			data.Highlight.Enabled = false
		end
		return
	end
	if doStyle or data.StyleStale then
		applyNPCStyle(draw)
		if data.VisSig ~= visSig then
			applyVisibility(draw)
			data.VisSig = visSig
		end
		if data.FontSig ~= fontSig then
			applyEspFontsToDraw(draw)
			data.FontSig = fontSig
		end
		updateHighlight(nil, data, model, Config.NPC.BoxColor)
		data.StyleStale = false
	end
	draw.Main.Visible = true
	draw.Main.Position = UDim2.fromOffset(pos.X + size.X * 0.5, pos.Y)
	draw.Main.Size = UDim2.fromOffset(size.X, size.Y)
	if doText or data.TextStale then
		-- Only compute/update what is enabled; identical values are not written
		-- back to the instances (every text write forces a GUI layout pass).
		if Config.Name.Enabled and data.LastName ~= model.Name then
			data.LastName = model.Name
			draw.Name.Text = model.Name
		end
		if Config.Distance.Enabled and data.LastDist ~= distance then
			data.LastDist = distance
			draw.Distance.Text = tostring(distance) .. "m"
		end
		if Config.Weapon.Enabled then
			local weapon = getWeapon(model)
			if data.LastWeapon ~= weapon then
				data.LastWeapon = weapon
				draw.Weapon.Text = weapon
			end
		end
		if Config.Flags.Enabled then
			local flagText
			if Config.Debug.ExampleFlags then
				flagText = getExampleFlagText()
			else
				flagText = "NPC"
			end
			if data.LastFlags ~= flagText then
				data.LastFlags = flagText
				draw.Flags.Text = flagText
			end
		end

		if Config.Healthbar.Enabled or Config.Healthbar.Text.Enabled then
			local maxHealth = math.max(humanoid.MaxHealth, 1)
			local ratio = math.clamp(humanoid.Health / maxHealth, 0, 1)
			local ratioChanged = data.LastRatio ~= ratio
			if ratioChanged then
				data.LastRatio = ratio
			end
			if Config.Healthbar.Enabled and ratioChanged then
				draw.HealthbarFade.Size = UDim2.new(1, -2, 1 - math.max(ratio, 0.01), 0)
			end
			if Config.Healthbar.Text.Enabled then
				local textBoundsY = draw.HealthText.TextBounds.Y
				if textBoundsY < 1 then
					textBoundsY = draw.HealthText.TextSize
				end
				-- Health text containment: its bottom rides the top of the colored fill
				-- (+2 px down nudge from the Position), clamped inside the bar.
				-- Endpoint tuning: 3 px higher at 100% health, 3 px lower at 0-1% health.
				local barH = math.max(draw.Healthbar.AbsoluteSize.Y, textBoundsY + 2)
				local textY = math.clamp((1 - ratio) * barH, textBoundsY - 3, barH + 1)
				draw.HealthText.Size = UDim2.new(0, 0, 0, textY)
				local healthText = tostring(math.floor(humanoid.Health + 0.5))
				if data.LastHealthText ~= healthText then
					data.LastHealthText = healthText
					draw.HealthText.Text = healthText
				end
				if ratioChanged then
					local highH = Config.Healthbar.High or Color3.fromRGB(0, 255, 0)
					local midH = Config.Healthbar.Mid or Color3.fromRGB(255, 165, 0)
					local lowH = Config.Healthbar.Low or Color3.fromRGB(255, 0, 0)
					draw.HealthText.TextColor3 = lowH:Lerp(midH, ratio):Lerp(highH, ratio)
				end
			end
		end
		data.TextStale = false
	end
end

local function scanNPCs()
	rebuildPlayerCharSet()
	local seen = {}
	for _, obj in ipairs(Workspace:GetDescendants()) do
		if obj:IsA("Model") and isNpcModel(obj) then
			seen[obj] = true
			if not npcESP[obj] then
				addNPCESP(obj)
			end
		end
	end
	for model in pairs(npcESP) do
		if not seen[model] or not model.Parent then
			removeNPCESP(model)
		end
	end
end

local lastNpcScan = 0
task.spawn(function()
	task.wait(0.5)
	if running then
		scanNPCs()
	end
end)
track(Workspace.DescendantAdded:Connect(function(obj)
	if not running or not Config.Enabled or not Config.ShowNPCs then
		return
	end
	if obj:IsA("Model") then
		task.defer(function()
			rebuildPlayerCharSet()
			addNPCESP(obj)
		end)
	elseif obj:IsA("Humanoid") or obj.Name == "HumanoidRootPart" then
		local model = obj.Parent
		if model and model:IsA("Model") then
			task.defer(function()
				rebuildPlayerCharSet()
				addNPCESP(model)
			end)
		end
	end
end))
track(Workspace.DescendantRemoving:Connect(function(obj)
	if npcESP[obj] then
		removeNPCESP(obj)
	end
end))

for _, player in ipairs(Players:GetPlayers()) do
	addESP(player)
end
track(Players.PlayerAdded:Connect(addESP))
track(Players.PlayerRemoving:Connect(removeESP))

--====================================================================
--  RENDER LOOP (throttled by Config.Performance)
--====================================================================
local lastRender, lastStyleTick, lastTextTick = 0, 0, 0
local espHidden = false -- everything already hidden after a disable?
local npcsHidden = false -- npc boxes already hidden after ShowNPCs off?

-- seconds between updates for a per-second rate (0 or less = every frame)
local function rateGap(rate)
	rate = tonumber(rate) or 0
	if rate <= 0 then
		return 0
	end
	return 1 / rate
end

local conn = RunService.RenderStepped:Connect(function()
	if not running then
		return
	end
	local now = os.clock()

	-- Frame cap: skip this frame entirely if we rendered too recently
	local renderGap = rateGap(Config.Performance.RenderRate)
	if renderGap > 0 and now - lastRender < renderGap then
		return
	end
	lastRender = now

	if not Config.Enabled then
		-- hide everything once, then idle (no per-frame work while off)
		if not espHidden then
			espHidden = true
			for _, data in pairs(playerESP) do
				data.Draw.Main.Visible = false
				if data.Highlight then
					data.Highlight.Enabled = false
				end
			end
			for _, data in pairs(npcESP) do
				data.Draw.Main.Visible = false
				if data.Highlight then
					data.Highlight.Enabled = false
				end
			end
		end
		return
	end
	espHidden = false

	-- Debug: keep the self-ESP in sync when IncludeSelf is toggled live
	if Config.Debug.IncludeSelf then
		if not playerESP[plr] then
			addESP(plr)
		end
	elseif playerESP[plr] then
		removeESP(plr)
	end

	-- Throttle expensive work: gradient/style rebuilds and text updates
	local doStyle = false
	local styleGap = rateGap(Config.Performance.StyleRate)
	if styleGap <= 0 or now - lastStyleTick >= styleGap then
		doStyle = true
		lastStyleTick = now
	end
	local doText = false
	local textGap = rateGap(Config.Performance.TextRate)
	if textGap <= 0 or now - lastTextTick >= textGap then
		doText = true
		lastTextTick = now
	end

	-- Per-frame context: read once and shared by every update below instead
	-- of once per player (camera, cull distance, feature flags, style keys)
	local cam = Workspace.CurrentCamera
	local camPos = cam and cam.CFrame.Position or nil
	local maxDistance = tonumber(Config.Performance.MaxDistance) or 0
	local hbTextCfg = Config.Healthbar.Text or {}
	local boxNeeded = Config.Box.Enabled
		or Config.BoxFill.Enabled
		or Config.BoxGlow.Enabled
		or Config.Healthbar.Enabled
		or hbTextCfg.Enabled
		or Config.Name.Enabled
		or Config.Distance.Enabled
		or Config.Weapon.Enabled
		or Config.Flags.Enabled
	local visSig = (Config.Box.Enabled and 1 or 0)
		+ (Config.BoxFill.Enabled and 2 or 0)
		+ (Config.BoxGlow.Enabled and 4 or 0)
		+ (Config.Healthbar.Enabled and 8 or 0)
		+ (hbTextCfg.Enabled and 16 or 0)
		+ (Config.Name.Enabled and 32 or 0)
		+ (Config.Distance.Enabled and 64 or 0)
		+ (Config.Weapon.Enabled and 128 or 0)
		+ (Config.Flags.Enabled and 256 or 0)
	local fontSig = (Config.Name.Enabled and "1" or "0") .. (Config.Name.Font or "")
		.. (Config.Name.Size or 12)
		.. "|" .. (Config.Distance.Enabled and "1" or "0") .. (Config.Distance.Font or "")
		.. (Config.Distance.Size or 12)
		.. "|" .. (Config.Weapon.Enabled and "1" or "0") .. (Config.Weapon.Font or "")
		.. (Config.Weapon.Size or 12)
		.. "|" .. (Config.Flags.Enabled and "1" or "0") .. (Config.Flags.Font or "")
		.. (Config.Flags.Size or 12)
		.. "|" .. (hbTextCfg.Enabled and "1" or "0") .. (hbTextCfg.Font or "")
		.. (hbTextCfg.Size or 12)

	for player, data in pairs(playerESP) do
		updatePlayer(player, data, doStyle, doText, cam, camPos, maxDistance, boxNeeded, visSig, fontSig)
	end

	if Config.ShowNPCs then
		npcsHidden = false
		-- periodic NPC rescan (Config.Performance.NpcScanInterval)
		local scanGap = math.max(tonumber(Config.Performance.NpcScanInterval) or 1, 0.05)
		if now - lastNpcScan >= scanGap then
			lastNpcScan = now
			scanNPCs()
		end
		for model, data in pairs(npcESP) do
			updateNPC(model, data, doStyle, doText, cam, camPos, maxDistance, boxNeeded, visSig, fontSig)
		end
	else
		-- hide once, then idle (no per-frame work while NPCs are off)
		if not npcsHidden then
			npcsHidden = true
			for _, data in pairs(npcESP) do
				data.Draw.Main.Visible = false
				if data.Highlight then
					data.Highlight.Enabled = false
				end
			end
		end
	end
end)
track(conn)

--====================================================================
--  CLEANUP
--====================================================================
local function Unload()
	running = false
	for _, connection in ipairs(connections) do
		pcall(function()
			if connection.Connected then
				connection:Disconnect()
			end
		end)
	end
	table.clear(connections)
	for player in pairs(playerESP) do
		removeESP(player)
	end
	for model in pairs(npcESP) do
		removeNPCESP(model)
	end
	if holder then
		holder:Destroy()
	end
	getgenv().CleanupPlayerESP = nil
	getgenv().ESPConfig = nil
	getgenv().EspLibrary = nil
end

--====================================================================
--  PUBLIC LIBRARY API
--  Drive the ESP from any UI library through these methods.
--====================================================================
local EspLibrary = {}
EspLibrary.Version = "1.0.0"
EspLibrary.Config = Config

-- Dotted-path helper: "Enabled", "Box.Enabled", "Healthbar.Text.Size", ...
local function resolveNode(path, create)
	local node = Config
	local key = nil
	for part in string.gmatch(tostring(path), "[^.]+") do
		if key ~= nil then
			local child = node[key]
			if type(child) ~= "table" then
				if not create then
					return nil, nil
				end
				child = {}
				node[key] = child
			end
			node = child
		end
		key = part
	end
	return node, key
end

-- Set any config value by dotted path. Chainable:
--   EspLibrary:Set("Enabled", true)
--   EspLibrary:Set("Box.High.Color", Color3.fromRGB(255, 0, 0))
--   EspLibrary:Set("Performance.RenderRate", 30)
function EspLibrary:Set(path, value)
	local node, key = resolveNode(path, true)
	if node and key then
		node[key] = value
		-- If a whole section was replaced, top it up with any missing
		-- default keys so the render loop never reads nil fields.
		if type(value) == "table" then
			local src = DEFAULTS
			for part in string.gmatch(tostring(path), "[^.]+") do
				if type(src) ~= "table" then
					src = nil
					break
				end
				src = src[part]
			end
			if type(src) == "table" then
				fillDefaults(value, src)
			end
		end
	end
	return self
end

-- Read any config value by dotted path (nil if the path doesn't exist)
function EspLibrary:Get(path)
	local node, key = resolveNode(path, false)
	if node and key then
		return node[key]
	end
	return nil
end

local function mergeInto(target, source)
	for k, v in pairs(source) do
		if type(v) == "table" and type(target[k]) == "table" then
			mergeInto(target[k], v)
		else
			target[k] = v
		end
	end
end

-- Deep-merge a table of overrides into the config in one call:
--   EspLibrary:Apply({ Enabled = true, Box = { Enabled = true } })
function EspLibrary:Apply(overrides)
	if type(overrides) == "table" then
		mergeInto(Config, overrides)
		fillDefaults(Config, DEFAULTS)
	end
	return self
end

function EspLibrary:IsRunning()
	return running
end

EspLibrary.Unload = Unload
getgenv().CleanupPlayerESP = Unload -- kept so older scripts can unload this too
getgenv().EspLibrary = EspLibrary

return EspLibrary
