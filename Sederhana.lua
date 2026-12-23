-- ARCHHUB · PAKET SEDERHANA
-- File ini DIBANGKITKAN dari test2.lua oleh build_paket.py.
-- Jangan diedit langsung: perubahan akan hilang saat dibangun ulang.

-- ARCHHUB  ·  Cyber Blueprint
--
-- Tab Waypoint : simpan / rename / favorite / delete / teleport (tombol atau klik 2x), delay per waypoint
-- Tab Notif    : Notifikasi Luck Server (in-game + webhook Discord opsional)
-- Tab Pinned   : fitur yang kamu pin (klik ikon ☆ di baris fitur)
-- Tab Settings : pengaturan hotkey terpusat, minimize, teleport, animasi UI, Anti AFK, Auto-Save
--                + info map yang sedang dimainkan (nama, PlaceId, GameId)
-- DETEKSI MAP  : nama map dibaca otomatis (MarketplaceService) dan tampil di header.
--                Fitur event bisa dibatasi hanya untuk map tertentu.
--
-- PENYIMPANAN  : waypoint + rekaman disimpan per map (map_<PlaceId>.json),
--                hotkey / pin / pengaturan disimpan global (settings.json).
--                Auto-save tertunda 1 detik, Save Now, Load From File, backup .bak,
--                serta Export/Import kode "ARCHHUB1:".
-- MIGRASI      : rekaman movement dari versi lama (recordings_v1.json) dimasukkan sekali
--                saat script ini pertama kali dijalankan di map mana pun. File lama tidak dihapus.
--
-- HOTKEY KUSTOM: atur seluruh hotkey dari halaman Settings.
--   Esc = batal, Backspace = kosongkan saat mengatur hotkey di Settings.
-- Default: B = minimize, R = record, P = replay.

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer

-- Keterangan paket untuk kartu di tab Beranda. Diisi ulang oleh gate di
-- paket Lengkap; di paket Sederhana nilainya tetap seperti di bawah.
local INFO_PAKET = {nama = "Sederhana", sampai = nil, catatan = "tanpa gate pelanggan"}

---------------------------------------------------------------------
-- TEMA (Cyber Blueprint)
---------------------------------------------------------------------
-- Tema "Senadi": kayu cokelat, tepi krem, salju, hijau pinus, merah berry.
local T = {
    bg         = Color3.fromHex("#1E120C"),
    bg2        = Color3.fromHex("#2A1810"),
    panel      = Color3.fromHex("#35221A"),
    panel2     = Color3.fromHex("#432C20"),
    line       = Color3.fromHex("#5C3B28"),
    accent     = Color3.fromHex("#E3A857"),
    accentDeep = Color3.fromHex("#B9702F"),
    text       = Color3.fromHex("#F6E7D3"),
    muted      = Color3.fromHex("#BFA288"),
    dark       = Color3.fromHex("#140B07"),
    danger     = Color3.fromHex("#CE4236"),
    ok         = Color3.fromHex("#5FAE4A"),
    warn       = Color3.fromHex("#F0B429"),
    off        = Color3.fromHex("#4A3124"),
    selected   = Color3.fromHex("#6B4423"),
    running    = Color3.fromHex("#2F4A24"),
    langit     = Color3.fromHex("#9CCBDD"),
}

---------------------------------------------------------------------
-- PENGATURAN
---------------------------------------------------------------------
local DEFAULT_DELAY = 5       -- detik (default delay tiap waypoint baru)
local MIN_DELAY = 0.5
local MAX_DELAY = 86400

local SAMPLE_INTERVAL = 0.1   -- rekam 10 titik per detik
local CORRECT_DIST = 4        -- stud; selisih > ini => snap ke jalur rekaman
local STEER_GAIN = 0.25       -- kekuatan arahan Humanoid kembali ke jalur
local LOOP_GAP = 2            -- jeda antar putaran replay (detik)
local MIN_SPEED, MAX_SPEED = 0.25, 3

---------------------------------------------------------------------
-- STATE
---------------------------------------------------------------------
local waypoints = {}
local selected = nil
local lastClickIndex, lastClickTime = nil, 0

local mode = "normal" -- "normal" | "max" | "min"
local connections = {}
local terapkanLayout  -- diisi setelah semua elemen UI dibuat

-- Bersihkan koneksi input dari eksekusi NadiHub sebelumnya (jika executor menyediakan getgenv).
local runtimeEnv = (type(getgenv) == "function" and getgenv()) or _G
-- Re-execute: matikan instance lama DULU (simpan datanya, hentikan semua loop, kunci
-- penyimpanannya) supaya instance lama tidak menimpa file setelah instance baru memuat.
if type(runtimeEnv.__ARCHHUB_SHUTDOWN) == "function" then
    pcall(runtimeEnv.__ARCHHUB_SHUTDOWN)
    runtimeEnv.__ARCHHUB_SHUTDOWN = nil
    task.wait(0.3) -- beri waktu loop lama berhenti
end
if type(runtimeEnv.__ARCHHUB_CONNECTIONS) == "table" then
    for _, oldConnection in ipairs(runtimeEnv.__ARCHHUB_CONNECTIONS) do
        pcall(function() oldConnection:Disconnect() end)
    end
end
runtimeEnv.__ARCHHUB_CONNECTIONS = connections

local animEnabled = true
local autosaveEnabled = true
local antiAfkEnabled = true
local legacyMigrated = false

-- rute waypoint
local routeRunning = false
local routeToken = 0
local routeIndex = nil
local loopEnabled = false

-- recorder
local recordings = {}
local recSelected = nil
local recCounter = 0
local recording = false
local playing = false
local paused = false
local playToken = 0
local replayLoop = false
local startMode = "start"     -- "start" | "nearest"
local replaySpeed = 1

-- auto grill / auto cook
local RARITY_TABS = {"Common", "Uncommon", "Rare", "Epic", "Legendary", "Unknown", "Forgotten"}
-- Preset kategori: satu pilihan mengatur kategori Grill + Cook sekaligus,
-- beserta jeda grill dan durasi sesi masak (cook = setengah jeda grill).
local PRESET_NAMES = {"Manual", "Unknown", "Forgotten"}
local RARITY_PRESETS = {
    Unknown   = {tab = "Unknown",   grill = 810},   -- 13m30s, cook 6m45s
    Forgotten = {tab = "Forgotten", grill = 1010}   -- 16m50s, cook 8m25s
}
local autoCfg = {
    preset = "Manual",    -- "Manual" | "Unknown" | "Forgotten"
    grillTab = "Unknown",
    grillInterval = 30,   -- detik antar siklus grill
    cookTab = "Common",
    cookRecipe = "",      -- kosong = kartu pertama
    cookPlus = 0,         -- berapa kali klik tombol +
    cookWait = 450,       -- detik sesi masak (7m30s); masak lagi baru bisa setelah sesi selesai
    clickMode = "Koneksi", -- "Koneksi" (panggil fungsi tombol) | "Virtual" (klik mouse virtual)
    rodBack = true,       -- sesudah siklus grill/cook & balik ke spot: pegang rod lagi + Auto rod ON
    settleDelay = 1,      -- detik; jeda sesudah tombol Giling/Masak ditekan sebelum teleport balik
    bagRefresh = true,    -- buka tas + bolak-balik tab sebelum grill supaya daftar ikan ter-refresh
    bagSell = false,      -- jual makanan (-> Diamond) lewat tas sebelum tiap siklus Cook
    sellMode = "Makanan Saja", -- "Makanan Saja" (daging tidak dijual, dipakai masak) | "Semua + Daging"
    autoRestock = false,  -- isi stok bahan otomatis sampai Stok Maks (siklus sendiri)
    restockGap = 120,     -- detik; jarak minimal antar siklus isi stok
    autoBuy = false,      -- beli bahan toko (Bahan Roti, Bumbu Dapur, ...) saat bahan kurang
    buyMinCoins = 0,      -- jangan beli kalau Coins sesudah beli di bawah angka ini
    buyMode = "Borong Semua", -- "Borong Semua" | "Borong Terpilih" | "Yang Kurang"
    buySelected = {},    -- [nama bahan] = true
    buyCatalog = {},     -- cache nama bahan hasil Scan Toko
    buyTimes = 10,        -- mode Borong: berapa kali tombol BELI ditekan per bahan
    buyMaxStock = 5000,   -- mode Borong: bahan yang stoknya sudah >= ini tidak dibeli (0 = tanpa batas)
    buyMax = 500          -- maksimal unit yang dibeli per bahan per siklus
}
local autoSpots = {grill = nil, cook = nil, fish = nil, toko = nil, event = nil, eventBack = nil} -- CFrame, disimpan per map
local autoRunning = false
local autoGrillOn, autoCookOn = false, false
local autoRestockOn = false
local autoMoved = false   -- true kalau siklus memindahkan karakter
local autoToken = 0
local autoStatusLbl
-- state fitur tambahan digabung dalam satu tabel supaya jumlah local top-level
-- tetap jauh di bawah batas 200 (beberapa executor, mis. Delta, menambah local sendiri)
local X = {}
X.autoCycleBusy = false -- true selama satu siklus grill/cook sedang berjalan

-- auto teleport event Amethyst Falls (Event Azure)
X.eventCfg = {
    activeDur = 1800,  -- detik event aktif (30m)
    breakDur = 1800,   -- detik istirahat (30m)
    anchor = nil       -- os.time() saat event terakhir dimulai (sinkron jadwal)
}
X.eventAutoOn = false
X.eventHoldSpot = nil   -- CFrame spot event selama karakter dipindah ke sana
-- X.eventStatusLbl
-- X.eventSyncManual       -- diisi di bagian AUTO TELEPORT EVENT

-- Machine Rod (kalibrasi mutasi rod)
X.mrCfg = {
    thr = 0.985,                   -- hanya tekan STOP kalau isi bar >= ambang ini (PERFECT)
    thrTimeout = 6,                -- detik; sesudah ini ambang turun ke 0.95 supaya tidak kehabisan waktu
    missOnFail = true,             -- kalau satu bar tidak PERFECT, bar berikutnya dibuat MISS
    precise = true,                -- Mode Presisi: perpanjang frame agar update bar jatuh di puncak
    lagMs = 3,                     -- jeda frame hasil belajar (otomatis)
    leadMs = 0,                    -- tekan STOP lebih awal (ms) kalau sering lewat penuh
    fpsBoost = true                -- setfpscap(240) selama kalibrasi supaya lebih presisi
}
X.machineBusy = false
X.mrLearn = {perfectMin = math.huge, goodMax = -math.huge} -- ambang grade yang teramati
-- X.machineStatusLbl
-- X.uiClick, X.uiConnClick: diisi dari blok klik Auto (dipakai kalibrasi Machine Rod)
X.eventMaps = {}        -- [tostring(PlaceId)] = true; kosong = fitur event boleh di semua map


-- Favorite Ikan (filter berlaku untuk Favorite All / Unfavorite All & saring tampilan)
X.fishCfg = {
    name = "",            -- cari nama (sebagian), kosong = semua
    mut = "Semua",        -- "Semua" | "Bermutasi" | "Tidak Bermutasi"
    minW = 0,             -- berat minimal kg (0 = bebas)
    maxW = 0,             -- berat maksimal kg (0 = bebas)
    filterView = false,   -- sembunyikan kartu yang tidak cocok di tas
    showBar = true,       -- tombol FAV ALL / UNFAV ALL di atas bar filter tas
    favTop = false        -- ikan favorit dikelompokkan di atas
}

-- Auto Pasang Pet per Lokasi (nama pet dipisah koma, maks 2)
X.petCfg = {
    enabled = false,
    autoRod = true,    -- sesudah ganti pet & rod dipegang lagi, tombol Auto rod dinyalakan
    presets = {
        amethyst = "Big Evo Penguin, Evo Azure",
        natal = "Big Evo Penguin, Big Evo Arctic Fox",
        other = ""   -- kosong = pet tidak diubah
    }
}
X.petBusy = false

-- Notifikasi Luck Server
X.luckCfg = {
    enabled = false,
    threshold = 10000000, -- notif kalau luck server >= angka ini
    linkEvent = false,    -- Auto Teleport Event Amethyst ON/OFF mengikuti ambang ini
    interval = 10,        -- detik antar cek
    webhook = ""          -- URL webhook Discord (opsional, untuk notif ke HP)
}

-- Auto Buka Crate Bait
X.crateCfg = {
    maxOpen = 0,   -- 0 = tanpa batas (sampai crate habis)
    keep = 0,      -- berhenti kalau sisa crate <= angka ini
    delay = 0.3,   -- jeda antar buka (detik)
    stopOn = "Storm Bait", -- berhenti kalau dapat bait ini (kosong = tidak berhenti)
    src = "Crate Bait (tas)", -- cara buka: "Crate Bait (tas)" | "Popup OPEN 1x/5x"
    -- Auto Buka Crate OPEN 1x/5x (popup crate dengan tombol OPEN 1x & OPEN 5x)
    b5Btn = "OPEN 5x",    -- tombol yang ditekan: "OPEN 5x" | "OPEN 1x"
    b5Max = 0             -- maks berapa kali tombol ditekan per sesi (0 = sampai habis)
}

-- Mode Ringan / FPS Boost
X.perfCfg = {
    on = false,
    fpsCap = 30    -- 0 = tanpa batas; butuh executor dengan setfpscap
}

-- Mancing Cepat (akselerator siklus mancing; lantai dibaca dari server)
X.ffCfg = {
    profile = "Seimbang",   -- "Seimbang" | "Maksimal" | "Aman" | "Kustom"
    scale = 0.35,           -- pengali jeda client (0 = sependek yang diizinkan klem)
    margin = 0.12,          -- detik tambahan di atas interval pacing server
    autoTune = true,        -- margin naik otomatis tiap kali server menolak
    minInterval = 0,        -- 0 = ikut server; > server = sengaja lebih lambat
    spoof = true,           -- tulis HasFishingSpeed lokal (membalik cabang cepat)
    autoPressAuto = true    -- tombol AUTO game ikut dinyalakan saat fitur ON
}

-- map yang sedang dimainkan (nama diisi async lewat MarketplaceService)
X.mapInfo = {
    placeId = game.PlaceId,
    gameId = game.GameId,
    name = nil,          -- contoh "100 Days at Sea", "Mount Senadi"
    onNameChanged = {}   -- callback saat nama map selesai dibaca
}
function X.mapName()
    return X.mapInfo.name or ("Place " .. tostring(X.mapInfo.placeId))
end
function X.eventAllowedHere()
    return next(X.eventMaps) == nil or X.eventMaps[tostring(X.mapInfo.placeId)] == true
end

-- modul penyimpanan (diisi di bagian PENYIMPANAN)
local Storage = {}

-- forward declaration
local toast, updateAllRows, showTab, refresh, refreshRec, rebuildPinned
local scheduleSave, saveNow, refreshHotkeyRows, stopAuto

---------------------------------------------------------------------
-- HELPER UI
---------------------------------------------------------------------
local function make(class, parent, props)
    local obj = Instance.new(class)
    for k, v in pairs(props) do
        obj[k] = v
    end
    obj.Parent = parent
    return obj
end

local function corner(obj, radius)
    return make("UICorner", obj, {CornerRadius = UDim.new(0, radius)})
end

local function stroke(obj, color, thickness, transparency)
    return make("UIStroke", obj, {
        Color = color,
        Thickness = thickness or 1,
        Transparency = transparency or 0,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    })
end

local function tw(obj, props, duration)
    if animEnabled then
        TweenService:Create(
            obj,
            TweenInfo.new(duration or 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            props
        ):Play()
    else
        for k, v in pairs(props) do
            obj[k] = v
        end
    end
end

local function sectionTitle(parent, text, order)
    return make("TextLabel", parent, {
        Size = UDim2.new(1, -6, 0, 20),
        LayoutOrder = order or 0,
        BackgroundTransparency = 1,
        Text = "// " .. text,
        TextColor3 = T.accent,
        TextSize = 12,
        Font = Enum.Font.Code,
        TextXAlignment = Enum.TextXAlignment.Left
    })
end

local function noteLabel(parent, text, order, color, height)
    -- AutomaticSize.Y: tinggi yang dikirim jadi tinggi minimum, lalu melar
    -- sendiri kalau teksnya makan lebih banyak baris di layar sempit.
    return make("TextLabel", parent, {
        Size = UDim2.new(1, -6, 0, height or 30),
        AutomaticSize = Enum.AutomaticSize.Y,
        LayoutOrder = order,
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = color or T.muted,
        TextSize = 11,
        Font = Enum.Font.Code,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top
    })
end

local function styledButton(parent, text, bg, textColor, height, order)
    local b = make("TextButton", parent, {
        Size = UDim2.new(1, 0, 0, height),
        LayoutOrder = order or 0,
        BackgroundColor3 = bg,
        Text = text,
        TextColor3 = textColor or T.text,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        AutoButtonColor = true
    })
    corner(b, 8)
    return b
end

local function clearPage(page)
    for _, c in ipairs(page:GetChildren()) do
        if c:IsA("GuiObject") then
            c:Destroy()
        end
    end
end

local function newScroll(parent)
    local s = make("ScrollingFrame", parent, {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = T.accent,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        Visible = false
    })
    make("UIListLayout", s, {
        Padding = UDim.new(0, 6),
        SortOrder = Enum.SortOrder.LayoutOrder
    })
    return s
end

---------------------------------------------------------------------
-- HELPER WAKTU
---------------------------------------------------------------------
-- 5 -> "5s", 90 -> "1m30s", 120 -> "2m"
local function fmtDuration(sec)
    sec = math.max(0, sec)
    if sec >= 60 then
        local m = math.floor(sec / 60)
        local s = math.floor((sec - m * 60) * 10 + 0.5) / 10
        if s <= 0 then
            return string.format("%gm", m)
        end
        return string.format("%gm%gs", m, s)
    end
    return string.format("%gs", math.floor(sec * 10 + 0.5) / 10)
end

-- terima: "5", "30s", "2m", "1m30s", "0.5"
local function parseDuration(text)
    text = string.lower((tostring(text or ""):gsub("%s+", "")))
    if text == "" then return nil end

    local value = tonumber(text)
    if not value then
        if not string.match(text, "^[%d%.ms]+$") then return nil end
        local mm = string.match(text, "(%d+%.?%d*)m")
        local ss = string.match(text, "(%d+%.?%d*)s")
        if not mm and not ss then return nil end
        value = (tonumber(mm) or 0) * 60 + (tonumber(ss) or 0)
    end

    if value ~= value then return nil end -- NaN
    return math.clamp(value, MIN_DELAY, MAX_DELAY)
end

---------------------------------------------------------------------
-- WINDOW (shell)
---------------------------------------------------------------------
local camera = workspace.CurrentCamera

---------------------------------------------------------------------
-- LAYOUT RESPONSIF
-- Tiga mode dipilih otomatis dari lebar layar, dan dihitung ulang kalau
-- layar berubah (HP diputar, jendela PC diubah, masuk/keluar fullscreen):
--   "sempit" (HP)       : tab jadi baris mendatar di atas, panel hampir satu layar
--   "sedang" (tablet)   : sidebar menyempit
--   "lebar"  (PC/laptop): sidebar penuh seperti biasa
-- SKALA memperbesar seluruh isi panel sekaligus (UIScale), jadi ukuran
-- huruf dan tombol ikut naik di layar kecil maupun 4K.
---------------------------------------------------------------------
local L = {
    mode     = "lebar",
    skala    = 1,
    sidebarW = 140,
    headerH  = 46,
    sentuh   = false,
}
local skalaManual = nil  -- diisi slider di Settings; nil = otomatis

local function viewportSize()
    local cam = workspace.CurrentCamera or camera
    local v = cam and cam.ViewportSize
    if not v or v.X < 1 or v.Y < 1 then return Vector2.new(1280, 720) end
    return v
end

-- Mengisi tabel L dari ukuran layar sekarang. Tidak menyentuh GUI.
local function hitungLayout()
    local v = viewportSize()
    local sentuh = UIS.TouchEnabled and not UIS.KeyboardEnabled

    local mode
    if v.X < 620 then mode = "sempit"
    elseif v.X < 980 then mode = "sedang"
    else mode = "lebar" end

    local skala = skalaManual
    if not skala then
        if mode == "sempit" then skala = 1.10
        elseif mode == "sedang" then skala = 1.05
        elseif v.X >= 2200 then skala = 1.30
        else skala = 1.00 end
        if sentuh then skala = skala + 0.05 end
    end
    skala = math.clamp(skala, 0.7, 1.8)

    -- Ukuran jendela ditulis dalam satuan UI; piksel di layar = satuan x skala.
    -- Dengan begitu panel ikut membesar di layar 4K, bukan tetap kecil di tengah,
    -- dan tetap dibatasi supaya selalu muat di layar kecil.
    local muatW, muatH = (v.X - 24) / skala, (v.Y - 24) / skala
    local nW, nH, mW, mH
    if mode == "sempit" then
        nW, nH = (v.X - 12) / skala, (v.Y - 20) / skala
        mW, mH = (v.X - 6) / skala, (v.Y - 10) / skala
    elseif mode == "sedang" then
        nW, nH = math.min(700, muatW), math.min(440, muatH)
        mW, mH = math.min(860, (v.X - 12) / skala), math.min(560, (v.Y - 12) / skala)
    else
        nW, nH = math.min(720, muatW), math.min(450, muatH)
        mW, mH = math.min(920, (v.X - 12) / skala), math.min(580, (v.Y - 12) / skala)
    end

    L.mode = mode
    L.sentuh = sentuh
    L.skala = skala
    L.headerH = (mode == "sempit") and 42 or 46
    L.sidebarW = (mode == "lebar") and 140 or ((mode == "sedang") and 104 or 0)
    -- tinggi baris tab mendatar di mode sempit (0 = sidebar vertikal)
    L.tabStripH = (mode == "sempit") and 34 or 0
    -- tombol lebih tinggi di layar sentuh supaya gampang dipencet
    L.tabH = (mode == "sempit") and 28 or ((sentuh or mode == "sedang") and 34 or 32)

    L.normalW = math.max(280, math.floor(nW))
    L.normalH = math.max(200, math.floor(nH))
    L.maxW = math.max(L.normalW, math.floor(mW))
    L.maxH = math.max(L.normalH, math.floor(mH))

    -- Halaman dua kolom (Waypoint, Record) baru ditumpuk atas-bawah kalau
    -- area isinya memang sempit DAN cukup tinggi. Di layar pendek-melebar
    -- (HP lanskap) dua kolom justru lebih enak dibaca.
    local lebarIsi, tinggiIsi
    if mode == "sempit" then
        lebarIsi = L.normalW - 20
        tinggiIsi = L.normalH - L.headerH - (4 + L.tabStripH + 6) - 26
    else
        lebarIsi = L.normalW - (12 + L.sidebarW + 12) - 12
        tinggiIsi = L.normalH - L.headerH - 38
    end
    L.halamanSempit = (lebarIsi < 430) and (tinggiIsi >= 300)
    return L
end

hitungLayout()

local NORMAL_W, NORMAL_H = L.normalW, L.normalH
local MAX_W, MAX_H = L.maxW, L.maxH
local NORMAL_SIZE = UDim2.fromOffset(NORMAL_W, NORMAL_H)
local MAX_SIZE = UDim2.fromOffset(MAX_W, MAX_H)
local HEADER_H = L.headerH  -- tinggi header, ikut mode layout

local playerGui = player:WaitForChild("PlayerGui")
-- bersihkan panel versi sebelumnya (nama lama ArchHub ikut dihapus)
for _, nama in ipairs({"NadiHub", "ArchHub"}) do
    local previousGui = playerGui:FindFirstChild(nama)
    if previousGui then
        previousGui:Destroy()
    end
end
for _, bind in ipairs({"NadiHubReplay", "ArchHubReplay"}) do
    pcall(function()
        RunService:UnbindFromRenderStep(bind)
    end)
end

local gui = Instance.new("ScreenGui")
gui.Name = "NadiHub"
gui.ResetOnSpawn = false
gui.DisplayOrder = 50
gui.Parent = playerGui

local main = make("Frame", gui, {
    Size = NORMAL_SIZE,
    Position = UDim2.new(0.5, -NORMAL_W / 2, 0.5, -NORMAL_H / 2),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BorderSizePixel = 0,
    ClipsDescendants = true
})
corner(main, 12)
stroke(main, T.accent, 1.5, 0.45)
make("UIGradient", main, {
    Color = ColorSequence.new(T.bg2, T.bg),
    Rotation = 90
})

-- Satu UIScale untuk seluruh isi panel: Size di bawah ditulis dalam satuan
-- UI, lalu dikalikan skala jadi piksel layar.
local mainScale = make("UIScale", main, {Scale = L.skala})

-- NadiHub insignia v2: orb gelap, cincin komet, huruf A rute, denyut waypoint.
-- Warna cincin: biru = idle, hijau = route/replay, merah = merekam.
local miniIcon = make("TextButton", gui, {
    Name = "NadiHubMiniIcon",
    Size = UDim2.fromOffset(64, 64),
    Position = UDim2.new(0.5, -32, 0, 0),
    BackgroundColor3 = T.dark,
    BorderSizePixel = 0,
    Text = "",
    AutoButtonColor = false,
    Visible = false,
    ZIndex = 100
})

do
    local white = Color3.new(1, 1, 1)

    local function round(obj)
        make("UICorner", obj, {CornerRadius = UDim.new(1, 0)})
        return obj
    end

    local function circle(x, y, size, color, z, transparency)
        return round(make("Frame", miniIcon, {
            Size = UDim2.fromOffset(size, size),
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromOffset(x, y),
            BackgroundColor3 = color,
            BackgroundTransparency = transparency or 0,
            BorderSizePixel = 0,
            ZIndex = z
        }))
    end

    local function line(x1, y1, x2, y2, color)
        local dx, dy = x2 - x1, y2 - y1
        local l = round(make("Frame", miniIcon, {
            Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 6, 6),
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
            Rotation = math.deg(math.atan2(dy, dx)),
            BackgroundColor3 = color,
            BorderSizePixel = 0,
            ZIndex = 103
        }))
        return l
    end

    round(miniIcon)

    -- cincin komet
    local ring = stroke(miniIcon, white, 3, 0)
    local comet = make("UIGradient", ring, {
        Color = ColorSequence.new(T.accent),
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0),
            NumberSequenceKeypoint.new(0.45, 0.25),
            NumberSequenceKeypoint.new(1, 0.9)
        })
    })

    -- cincin dalam tipis
    local halo = circle(32, 32, 52, T.panel2, 101)
    local haloStroke = stroke(halo, T.accent, 1, 0.75)

    line(32, 18, 21, 46, white)
    line(32, 18, 43, 46, white)
    local bar = line(25, 37, 39, 37, T.accent)

    -- denyut di puncak A
    local pulse = circle(32, 18, 12, white, 102, 1)
    local pulseStroke = stroke(pulse, T.accent, 1.5, 0)
    circle(32, 18, 12, white, 104)
    local core = circle(32, 18, 6, T.accent, 105)

    table.insert(connections, RunService.RenderStepped:Connect(function()
        if not miniIcon.Visible then return end

        local color = T.accent
        if recording then
            color = T.danger
        elseif routeRunning or playing or autoRunning then
            color = T.ok
        end
        comet.Color = ColorSequence.new(color)
        haloStroke.Color = color
        pulseStroke.Color = color
        bar.BackgroundColor3 = color
        core.BackgroundColor3 = color

        if animEnabled then
            local now = os.clock()
            comet.Rotation = (now * 120) % 360
            local p = (now % 1.6) / 1.6
            pulse.Size = UDim2.fromOffset(12 + p * 14, 12 + p * 14)
            pulseStroke.Transparency = p
        else
            pulseStroke.Transparency = 1
        end
    end))

    -- ikon mini ikut skala tampilan, jadi tetap enak dipencet di HP dan 4K
    local scale = make("UIScale", miniIcon, {Scale = L.skala})
    X.miniScale = scale
    miniIcon.MouseEnter:Connect(function() tw(scale, {Scale = L.skala * 1.08}) end)
    miniIcon.MouseLeave:Connect(function() tw(scale, {Scale = L.skala}) end)
end

-- HEADER
local header = make("Frame", main, {
    Size = UDim2.new(1, 0, 0, HEADER_H),
    BackgroundTransparency = 1
})

local brandLbl = make("TextLabel", header, {
    Size = UDim2.fromOffset(160, 24),
    Position = UDim2.fromOffset(16, 4),
    BackgroundTransparency = 1,
    RichText = true,
    Text = 'Nadi<font color="#E3A857">Hub</font>',
    TextColor3 = T.text,
    TextSize = 22,
    Font = Enum.Font.GothamBold,
    TextXAlignment = Enum.TextXAlignment.Left
})

X.headerMapLbl = make("TextLabel", header, {
    Size = UDim2.fromOffset(260, 12),
    Position = UDim2.fromOffset(17, 28),
    BackgroundTransparency = 1,
    Text = "MAP: mendeteksi...",
    TextColor3 = T.muted,
    TextSize = 9,
    Font = Enum.Font.Code,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd
})

-- DETEKSI MAP: nama place dari MarketplaceService (fallback: game.Name / PlaceId)
function X.setMapName(name)
    if type(name) ~= "string" or name == "" then return end
    X.mapInfo.name = name
    X.headerMapLbl.Text = "MAP: " .. string.upper(name)
    for _, cb in ipairs(X.mapInfo.onNameChanged) do
        pcall(cb, name)
    end
end
X.headerMapLbl.Text = "MAP: " .. X.mapName()
task.spawn(function()
    local MarketplaceService = game:GetService("MarketplaceService")
    for _ = 1, 3 do
        local ok, info = pcall(function()
            return MarketplaceService:GetProductInfo(game.PlaceId)
        end)
        if ok and type(info) == "table" and type(info.Name) == "string" and info.Name ~= "" then
            X.setMapName(info.Name)
            return
        end
        task.wait(3)
    end
    if game.Name ~= "" and game.Name ~= "Game" then
        X.setMapName(game.Name)
    end
end)

local function headerButton(text, offsetFromRight, color)
    local b = make("TextButton", header, {
        Size = UDim2.fromOffset(28, 26),
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -offsetFromRight, 0.5, 0),
        BackgroundColor3 = T.panel,
        Text = text,
        TextColor3 = color or T.text,
        Font = Enum.Font.GothamBold,
        TextSize = 13
    })
    corner(b, 7)
    stroke(b, T.line, 1, 0)
    return b
end

local closeBtn = headerButton("✕", 12, T.danger)
local maxBtn = headerButton("□", 46, T.text)
local minBtn = headerButton("–", 80, T.text)

local searchBox = make("TextBox", header, {
    Size = UDim2.fromOffset(180, 28),
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -118, 0.5, 0),
    BackgroundColor3 = T.panel,
    PlaceholderText = "Search features...",
    PlaceholderColor3 = T.muted,
    Text = "",
    TextColor3 = T.text,
    ClearTextOnFocus = false,
    Font = Enum.Font.Code,
    TextSize = 12
})
corner(searchBox, 8)
stroke(searchBox, T.line, 1, 0)

-- garis pemisah header (glow memudar ke kanan)
local headerLine
do
    headerLine = make("Frame", main, {
        Size = UDim2.new(1, -24, 0, 1),
        Position = UDim2.fromOffset(12, HEADER_H - 1),
        BackgroundColor3 = T.accent,
        BackgroundTransparency = 0.2,
        BorderSizePixel = 0
    })
    make("UIGradient", headerLine, {
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0),
            NumberSequenceKeypoint.new(1, 1)
        })
    })
end

-- BODY
local body = make("Frame", main, {
    Size = UDim2.new(1, 0, 1, -HEADER_H),
    Position = UDim2.fromOffset(0, HEADER_H),
    BackgroundTransparency = 1,
    ClipsDescendants = true
})

local sidebar = make("ScrollingFrame", body, {
    Size = UDim2.new(0, 140, 1, -38),
    Position = UDim2.fromOffset(12, 8),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 2,
    ScrollBarImageColor3 = T.accent,
    ScrollingDirection = Enum.ScrollingDirection.Y,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y
})
local sidebarLayout = make("UIListLayout", sidebar, {
    Padding = UDim.new(0, 4),
    SortOrder = Enum.SortOrder.LayoutOrder
})

local sidebarDivider = make("Frame", body, {
    Size = UDim2.new(0, 1, 1, -38),
    Position = UDim2.fromOffset(156, 8),
    BackgroundColor3 = T.line,
    BorderSizePixel = 0
})

local pageHost = make("Frame", body, {
    Size = UDim2.new(1, -174, 1, -38),
    Position = UDim2.fromOffset(164, 8),
    BackgroundTransparency = 1
})

-- FOOTER
local footerLabel
local footerBrand
do
    local footer = make("Frame", body, {
        Size = UDim2.new(1, 0, 0, 22),
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 0, 1, 0),
        BackgroundTransparency = 1
    })

    footerLabel = make("TextLabel", footer, {
        Size = UDim2.new(1, -150, 1, 0),
        Position = UDim2.fromOffset(14, 0),
        BackgroundTransparency = 1,
        Text = "Ready",
        TextColor3 = T.muted,
        TextSize = 10,
        Font = Enum.Font.Code,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd
    })

    footerBrand = make("TextLabel", footer, {
        Size = UDim2.fromOffset(130, 22),
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -14, 0, 0),
        BackgroundTransparency = 1,
        Text = "NADIHUB · LOCAL",
        TextColor3 = T.muted,
        TextTransparency = 0.4,
        TextSize = 9,
        Font = Enum.Font.Code,
        TextXAlignment = Enum.TextXAlignment.Right
    })
end

local toastToken = 0
toast = function(text, color)
    toastToken += 1
    local token = toastToken
    footerLabel.Text = text
    footerLabel.TextColor3 = color or T.muted
    task.delay(4, function()
        if toastToken == token and footerLabel.Parent then
            footerLabel.Text = "Ready"
            footerLabel.TextColor3 = T.muted
        end
    end)
end

---------------------------------------------------------------------
-- PAGES
---------------------------------------------------------------------
local pages = {}

pages.home = newScroll(pageHost)   -- tab pertama: profil & ringkasan
pages.wp = make("Frame", pageHost, {
    Size = UDim2.new(1, 0, 1, 0),
    BackgroundTransparency = 1,
    Visible = false
})
pages.route = newScroll(pageHost)
pages.rec = make("Frame", pageHost, {
    Size = UDim2.new(1, 0, 1, 0),
    BackgroundTransparency = 1,
    Visible = false
})
pages.auto = newScroll(pageHost)
pages.crate = newScroll(pageHost)
pages.fish = newScroll(pageHost)
pages.amethyst = newScroll(pageHost)
pages.notif = newScroll(pageHost)
pages.pet = newScroll(pageHost)
pages.pinned = newScroll(pageHost)
pages.settings = newScroll(pageHost)
pages.search = newScroll(pageHost)

---------------------------------------------------------------------
-- PAGE WAYPOINT: UI
---------------------------------------------------------------------
local filterBox = make("TextBox", pages.wp, {
    Size = UDim2.new(1, -206, 0, 30),
    BackgroundColor3 = T.panel,
    PlaceholderText = "Filter waypoint...",
    PlaceholderColor3 = T.muted,
    Text = "",
    TextColor3 = T.text,
    ClearTextOnFocus = false,
    Font = Enum.Font.Code,
    TextSize = 12
})
corner(filterBox, 8)
stroke(filterBox, T.line, 1, 0)

local list = make("ScrollingFrame", pages.wp, {
    Size = UDim2.new(1, -206, 1, -36),
    Position = UDim2.fromOffset(0, 36),
    BackgroundColor3 = T.panel,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    ScrollBarImageColor3 = T.accent,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y
})
corner(list, 8)
stroke(list, T.line, 1, 0)
make("UIListLayout", list, {
    Padding = UDim.new(0, 4),
    SortOrder = Enum.SortOrder.LayoutOrder
})
make("UIPadding", list, {
    PaddingTop = UDim.new(0, 4),
    PaddingLeft = UDim.new(0, 4),
    PaddingRight = UDim.new(0, 4),
    PaddingBottom = UDim.new(0, 4)
})

local wpRight = make("ScrollingFrame", pages.wp, {
    Size = UDim2.new(0, 196, 1, 0),
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, 0, 0, 0),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 0,
    ScrollingDirection = Enum.ScrollingDirection.Y,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y
})
make("UIListLayout", wpRight, {
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder
})

local saveBtn = styledButton(wpRight, "+ SAVE POSITION", T.accent, T.dark, 36, 1)

local tpBtn = styledButton(wpRight, "TELEPORT", T.panel2, T.accent, 36, 2)
stroke(tpBtn, T.accent, 1, 0.3)

local delayRow = make("Frame", wpRight, {
    Size = UDim2.new(1, 0, 0, 30),
    LayoutOrder = 3,
    BackgroundTransparency = 1
})
make("TextLabel", delayRow, {
    Size = UDim2.fromOffset(50, 30),
    BackgroundTransparency = 1,
    Text = "Delay",
    TextColor3 = T.muted,
    TextSize = 11,
    Font = Enum.Font.Code,
    TextXAlignment = Enum.TextXAlignment.Left
})
local delayBox = make("TextBox", delayRow, {
    Size = UDim2.new(1, -54, 1, 0),
    Position = UDim2.fromOffset(54, 0),
    BackgroundColor3 = T.panel,
    PlaceholderText = "5s / 2m / 1m30s",
    PlaceholderColor3 = T.muted,
    Text = "",
    TextColor3 = T.text,
    ClearTextOnFocus = false,
    Font = Enum.Font.Code,
    TextSize = 12
})
corner(delayBox, 8)
stroke(delayBox, T.line, 1, 0)

local wpActionRow = make("Frame", wpRight, {
    Size = UDim2.new(1, 0, 0, 30),
    LayoutOrder = 4,
    BackgroundTransparency = 1
})
make("UIListLayout", wpActionRow, {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder
})

local function halfButton(parent, text, order, color, textColor)
    local b = make("TextButton", parent, {
        Size = UDim2.new(0.5, -3, 1, 0),
        LayoutOrder = order,
        BackgroundColor3 = color,
        Text = text,
        TextColor3 = textColor or T.text,
        Font = Enum.Font.GothamBold,
        TextSize = 11
    })
    corner(b, 8)
    return b
end

local renameBtn = halfButton(wpActionRow, "RENAME", 1, T.panel2)
local favBtn = halfButton(wpActionRow, "FAVORITE", 2, T.panel2)

X.islandBtn = styledButton(wpRight, "+ LOKASI PULAU", T.panel2, T.ok, 30, 5)
stroke(X.islandBtn, T.ok, 1, 0.55)

local deleteBtn = styledButton(wpRight, "DELETE", T.panel, T.danger, 30, 6)
stroke(deleteBtn, T.danger, 1, 0.55)

local wpInfo = make("TextLabel", wpRight, {
    Size = UDim2.new(1, 0, 0, 60),
    LayoutOrder = 7,
    BackgroundTransparency = 1,
    Text = "Selected: none",
    TextColor3 = T.muted,
    TextSize = 11,
    Font = Enum.Font.Code,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top
})

local function setInfo(text)
    wpInfo.Text = text
end

---------------------------------------------------------------------
-- PAGE ROUTE: UI (baris fitur ditambahkan nanti)
---------------------------------------------------------------------
sectionTitle(pages.route, "AUTO ROUTE", 0)
local routeStatus = noteLabel(pages.route, "Rute: idle", 100, T.ok, 20)
noteLabel(pages.route, "Delay tiap waypoint diatur di tab Waypoint (kolom Delay). Rute berjalan sesuai urutan list.", 101, T.muted, 44)

local function setStatus(text)
    routeStatus.Text = text
end

---------------------------------------------------------------------
-- PAGE RECORD: UI
---------------------------------------------------------------------
local recLeft = make("Frame", pages.rec, {
    Size = UDim2.new(0, 210, 1, 0),
    BackgroundTransparency = 1
})

local recList = make("ScrollingFrame", recLeft, {
    Size = UDim2.new(1, 0, 1, -36),
    BackgroundColor3 = T.panel,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    ScrollBarImageColor3 = T.accent,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y
})
corner(recList, 8)
stroke(recList, T.line, 1, 0)
make("UIListLayout", recList, {
    Padding = UDim.new(0, 4),
    SortOrder = Enum.SortOrder.LayoutOrder
})
make("UIPadding", recList, {
    PaddingTop = UDim.new(0, 4),
    PaddingLeft = UDim.new(0, 4),
    PaddingRight = UDim.new(0, 4),
    PaddingBottom = UDim.new(0, 4)
})

local recActionRow = make("Frame", recLeft, {
    Size = UDim2.new(1, 0, 0, 30),
    AnchorPoint = Vector2.new(0, 1),
    Position = UDim2.new(0, 0, 1, 0),
    BackgroundTransparency = 1
})
make("UIListLayout", recActionRow, {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder
})
local recRenameBtn = halfButton(recActionRow, "RENAME", 1, T.panel2)
local recDeleteBtn = halfButton(recActionRow, "DELETE", 2, T.panel, T.danger)
stroke(recDeleteBtn, T.danger, 1, 0.55)

local recRight = newScroll(pages.rec)
recRight.Position = UDim2.fromOffset(220, 0)
recRight.Size = UDim2.new(1, -220, 1, 0)
recRight.Visible = true

sectionTitle(recRight, "RECORDER", 0)

-- baris speed
local speedRow = make("Frame", recRight, {
    Size = UDim2.new(1, -6, 0, 40),
    LayoutOrder = 100,
    BackgroundColor3 = T.panel
})
corner(speedRow, 8)
stroke(speedRow, T.line, 1, 0)
make("TextLabel", speedRow, {
    Size = UDim2.new(1, -90, 1, 0),
    Position = UDim2.fromOffset(14, 0),
    BackgroundTransparency = 1,
    Text = "Replay Speed",
    TextColor3 = T.text,
    TextSize = 13,
    Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left
})
local speedBox = make("TextBox", speedRow, {
    Size = UDim2.fromOffset(64, 24),
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -10, 0.5, 0),
    BackgroundColor3 = T.panel2,
    Text = "1x",
    TextColor3 = T.text,
    ClearTextOnFocus = false,
    Font = Enum.Font.Code,
    TextSize = 12
})
corner(speedBox, 6)
stroke(speedBox, T.line, 1, 0)

local recStatusLbl = noteLabel(recRight, "Idle", 101, T.ok, 18)
local recInfoLbl = noteLabel(recRight, "Belum ada rekaman", 102, T.muted, 30)

sectionTitle(recRight, "PERSISTENT STORAGE", 103)
local storageStatus = noteLabel(recRight, "Storage: memeriksa...", 104, T.muted, 44)

-- kolom tempel kode import
local importBox
do
    local importRow = make("Frame", recRight, {
        Size = UDim2.new(1, -6, 0, 34),
        LayoutOrder = 113,
        BackgroundColor3 = T.panel
    })
    corner(importRow, 8)
    stroke(importRow, T.line, 1, 0)
    importBox = make("TextBox", importRow, {
        Size = UDim2.new(1, -16, 1, 0),
        Position = UDim2.fromOffset(8, 0),
        BackgroundTransparency = 1,
        PlaceholderText = "Tempel kode export (kosong = import.txt)",
        PlaceholderColor3 = T.muted,
        Text = "",
        TextColor3 = T.text,
        ClearTextOnFocus = false,
        Font = Enum.Font.Code,
        TextSize = 11,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClipsDescendants = true
    })
end

local function setRecStatus(text) recStatusLbl.Text = text end
local function setRecInfo(text) recInfoLbl.Text = text end

---------------------------------------------------------------------
-- HELPER KARAKTER
---------------------------------------------------------------------
local function getRoot()
    local char = player.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
    local char = player.Character
    return char and char:FindFirstChildOfClass("Humanoid")
end

-- root hanya valid kalau karakter masih hidup
local function getAliveRoot()
    local char = player.Character
    if not char then return nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    if root and hum and hum.Health > 0 then
        return root
    end
    return nil
end

local function promptRename(parent, currentName, onDone)
    local box = make("TextBox", parent, {
        Size = UDim2.fromOffset(240, 38),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.4),
        BackgroundColor3 = T.panel2,
        Text = currentName,
        TextColor3 = T.text,
        ClearTextOnFocus = false,
        Font = Enum.Font.Code,
        TextSize = 13,
        ZIndex = 10
    })
    corner(box, 8)
    stroke(box, T.accent, 1.5, 0)

    box.FocusLost:Connect(function()
        local text = box.Text
        box:Destroy()
        onDone(text)
    end)
    box:CaptureFocus()
end

---------------------------------------------------------------------
-- TELEPORT
---------------------------------------------------------------------
local function teleportTo(wp)
    if not wp then
        setInfo("Pilih waypoint dulu")
        return
    end

    local root = getRoot()
    if not root then
        setInfo("Karakter tidak ditemukan")
        return
    end

    -- reset kecepatan agar tidak terlempar setelah pindah
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero

    -- naik 3 stud supaya tidak menyangkut di lantai
    root.CFrame = wp.cframe + Vector3.new(0, 3, 0)

    setInfo("Teleported: " .. wp.name)
end

---------------------------------------------------------------------
-- LIST WAYPOINT
---------------------------------------------------------------------
local function syncDelayBox()
    if delayBox:IsFocused() then return end
    local wp = selected and waypoints[selected]
    delayBox.Text = wp and fmtDuration(wp.delay) or ""
end

refresh = function()
    for _, child in ipairs(list:GetChildren()) do
        if child:IsA("TextButton") then
            child:Destroy()
        end
    end

    local filtered = {}
    local query = string.lower(filterBox.Text)

    for i, wp in ipairs(waypoints) do
        if string.find(string.lower(wp.name), query, 1, true) then
            table.insert(filtered, {data = wp, index = i})
        end
    end

    table.sort(filtered, function(a, b)
        if a.data.favorite ~= b.data.favorite then
            return a.data.favorite
        end
        return a.index < b.index
    end)

    for order, item in ipairs(filtered) do
        local wp = item.data
        local index = item.index

        local color = T.panel2
        if routeRunning and routeIndex == index then
            color = T.running          -- waypoint yang sedang dijalankan rute
        elseif selected == index then
            color = T.selected
        end

        local btn = make("TextButton", list, {
            Size = UDim2.new(1, -6, 0, 30),
            LayoutOrder = order,
            BackgroundColor3 = color,
            Text = (wp.favorite and "★ " or "   ") .. wp.name .. "  ·  " .. fmtDuration(wp.delay),
            TextColor3 = T.text,
            TextXAlignment = Enum.TextXAlignment.Left,
            Font = Enum.Font.Gotham,
            TextSize = 12,
            AutoButtonColor = false
        })
        corner(btn, 6)
        make("UIPadding", btn, {PaddingLeft = UDim.new(0, 8)})
        if selected == index then
            stroke(btn, T.accent, 1, 0.3)
        end

        btn.MouseButton1Click:Connect(function()
            local now = os.clock()

            -- klik dua kali pada item yang sama = teleport
            if lastClickIndex == index and now - lastClickTime < 0.4 then
                lastClickIndex = nil
                selected = index
                teleportTo(wp)
                refresh()
                return
            end

            lastClickIndex = index
            lastClickTime = now
            selected = index
            setInfo("Selected: " .. wp.name .. "\nDelay: " .. fmtDuration(wp.delay))
            refresh()
        end)
    end

    syncDelayBox()
end

-- dipakai tombol + SAVE POSITION dan hotkey "Simpan Posisi Sekarang"
function X.simpanPosisiSekarang()
    local root = getRoot()
    if not root then
        toast("Karakter tidak ditemukan", T.warn)
        return
    end

    local number = #waypoints + 1
    table.insert(waypoints, {
        name = "Waypoint " .. number,
        cframe = root.CFrame,
        favorite = false,
        delay = DEFAULT_DELAY
    })

    selected = #waypoints
    setInfo("Saved: " .. waypoints[selected].name)
    toast("Posisi disimpan: " .. waypoints[selected].name, T.ok)
    refresh()
    scheduleSave()
end

saveBtn.MouseButton1Click:Connect(X.simpanPosisiSekarang)

filterBox:GetPropertyChangedSignal("Text"):Connect(function() refresh() end)

tpBtn.MouseButton1Click:Connect(function()
    if not selected or not waypoints[selected] then
        setInfo("Pilih waypoint dulu")
        return
    end
    teleportTo(waypoints[selected])
end)

delayBox.FocusLost:Connect(function()
    local wp = selected and waypoints[selected]
    if not wp then
        setInfo("Pilih waypoint dulu")
        delayBox.Text = ""
        return
    end

    local value = parseDuration(delayBox.Text)
    if value then
        wp.delay = value
        setInfo(wp.name .. "\nDelay: " .. fmtDuration(value))
        scheduleSave()
    else
        setInfo("Delay tidak valid (contoh: 5, 30s, 2m, 1m30s)")
    end
    delayBox.Text = fmtDuration(wp.delay)
    refresh()
end)

renameBtn.MouseButton1Click:Connect(function()
    if not selected or not waypoints[selected] then
        setInfo("Pilih waypoint dulu")
        return
    end
    local wp = waypoints[selected]
    promptRename(pages.wp, wp.name, function(text)
        if text ~= "" then
            wp.name = text
            setInfo("Selected: " .. wp.name .. "\nDelay: " .. fmtDuration(wp.delay))
            scheduleSave()
        end
        refresh()
    end)
end)

favBtn.MouseButton1Click:Connect(function()
    if not selected or not waypoints[selected] then return end
    waypoints[selected].favorite = not waypoints[selected].favorite
    refresh()
    scheduleSave()
end)

deleteBtn.MouseButton1Click:Connect(function()
    if not selected or not waypoints[selected] then return end
    table.remove(waypoints, selected)
    selected = nil
    lastClickIndex = nil
    setInfo("Selected: none")
    refresh()
    scheduleSave()
end)

---------------------------------------------------------------------
-- LOKASI PULAU: tambah waypoint siap pakai per pulau
--   1. titik tetap dari data dump map Gunung Senadi (Summit, Pulau Natal)
--   2. dipindai dari dunia: area memancing ("Area ..."), portal, spot event tersimpan
-- Hanya menambah waypoint lokal; yang namanya sudah ada tidak diduplikat.
---------------------------------------------------------------------
do
    local SENADI_PLACE = 96058414266541
    -- {nama, posisi berdiri, titik yang dihadap}
    local PRESETS = {
        {"[Summit] Area Masak & Toko Bahan", Vector3.new(-6958.0, 2238.1, 22437.0), Vector3.new(-6963.7, 2238.1, 22441.1)},
        {"[Summit] Meja Bungkus Kado", Vector3.new(-6920.5, 2238.2, 22433.2), Vector3.new(-6915.0, 2238.2, 22433.1)},
        {"[Summit] Papan Leaderboard", Vector3.new(-6937.0, 2236.0, 22470.0), Vector3.new(-6937.0, 2236.0, 22483.3)},
        {"[Pulau Natal] Rumah Kado (tengah)", Vector3.new(-8945.0, 2232.0, 23275.0), Vector3.new(-8963.8, 2235.0, 23289.2)},
        {"[Pulau Natal] Toko Santa", Vector3.new(-8680.0, 2230.0, 23178.0), Vector3.new(-8672.2, 2233.3, 23171.0)},
        {"[Pulau Natal] Gua Frostfin", Vector3.new(-8622.0, 2235.5, 23158.0), Vector3.new(-8612.0, 2235.5, 23151.2)},
        {"[Pulau Natal] Portal ke Summit", Vector3.new(-8818.0, 2238.7, 23332.0), Vector3.new(-8810.1, 2238.7, 23342.2)},
    }

    local function hasName(name)
        for _, wp in ipairs(waypoints) do
            if wp.name == name then return true end
        end
        return false
    end

    local function ground(pos)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = {player.Character}
        local hit = workspace:Raycast(pos + Vector3.new(0, 30, 0), Vector3.new(0, -200, 0), params)
        return hit and hit.Position or pos
    end

    local function add(list, name, pos, look)
        if hasName(name) then return end
        local cf
        if look and (Vector3.new(look.X, 0, look.Z) - Vector3.new(pos.X, 0, pos.Z)).Magnitude > 0.5 then
            cf = CFrame.lookAt(pos, Vector3.new(look.X, pos.Y, look.Z))
        else
            cf = CFrame.new(pos)
        end
        table.insert(waypoints, {name = name, cframe = cf, favorite = false, delay = DEFAULT_DELAY})
        table.insert(list, name)
    end

    local function scanWorld(list)
        for _, d in ipairs(workspace:GetDescendants()) do
            -- area memancing (mis. "Area Pulau Natal", "Area Amethyst Falls")
            if d:IsA("BasePart") and string.sub(d.Name, 1, 5) == "Area " then
                local zone = string.sub(d.Name, 6)
                local top = d.Position + Vector3.new(0, d.Size.Y / 2, 0)
                add(list, "[" .. zone .. "] Area Memancing", ground(top), nil)
            -- portal antar pulau: berdiri 8 stud di depannya (tidak masuk portal)
            elseif d:IsA("Model") and string.find(string.lower(d.Name), "portal", 1, true) then
                local ok, cf = pcall(function() return d:GetPivot() end)
                if ok then
                    local p = cf.Position
                    local stand = ground(p + cf.LookVector * 8)
                    add(list, "[Portal] " .. d.Name, stand, p)
                end
            end
        end
    end

    X.islandBtn.MouseButton1Click:Connect(function()
        local added = {}
        if game.PlaceId == SENADI_PLACE then
            for _, p in ipairs(PRESETS) do add(added, p[1], p[2], p[3]) end
        end
        pcall(scanWorld, added)
        if autoSpots.event then
            if not hasName("[Gua Event] Spot Event (tersimpan)") then
                table.insert(waypoints, {name = "[Gua Event] Spot Event (tersimpan)", cframe = autoSpots.event,
                    favorite = false, delay = DEFAULT_DELAY})
                table.insert(added, "[Gua Event] Spot Event (tersimpan)")
            end
        end
        if #added == 0 then
            toast("Tidak ada lokasi baru (semua sudah ada di daftar)", T.muted)
            return
        end
        toast("Ditambah " .. #added .. " lokasi pulau", T.ok)
        setInfo("Lokasi baru:\n" .. table.concat(added, "\n"))
        refresh()
        scheduleSave()
    end)
end

---------------------------------------------------------------------
-- AUTO ROUTE (WAYPOINT)
---------------------------------------------------------------------
local function stopRoute(message)
    if not routeRunning then return end
    routeRunning = false
    routeToken += 1          -- membatalkan thread rute yang sedang berjalan
    routeIndex = nil
    setStatus(message or "Rute dihentikan")
    updateAllRows()
    refresh()
end

local function startRoute()
    if routeRunning then return end
    if recording or playing or autoRunning then
        toast("Hentikan rekaman/replay/auto dulu", T.warn)
        return
    end
    if #waypoints == 0 then
        setStatus("Belum ada waypoint untuk dijalankan")
        toast("Belum ada waypoint", T.warn)
        return
    end

    routeRunning = true
    routeToken += 1
    local token = routeToken
    updateAllRows()

    local function alive()
        return routeRunning and routeToken == token
    end

    task.spawn(function()
        local i = 1

        while alive() do
            local wp = waypoints[i]

            if not wp then
                -- waypoint habis (atau terhapus saat rute berjalan)
                if loopEnabled and #waypoints > 0 then
                    i = 1
                else
                    break
                end
            else
                -- tunggu karakter hidup (misal setelah respawn)
                local root = getAliveRoot()
                while not root and alive() do
                    setStatus("Menunggu karakter respawn...")
                    task.wait(0.5)
                    root = getAliveRoot()
                end
                if not alive() then break end

                routeIndex = i
                refresh()
                teleportTo(wp)

                local lastRoot = root
                local elapsed = 0

                -- hitung mundur; delay dibaca ulang tiap langkah supaya perubahan langsung berlaku
                while alive() and elapsed < wp.delay do
                    local r = getAliveRoot()
                    if not r then
                        setStatus("Karakter mati, menunggu respawn...")
                        task.wait(0.5)
                    else
                        if r ~= lastRoot then
                            -- karakter baru muncul: teleport ulang ke waypoint ini
                            lastRoot = r
                            task.wait(0.3)
                            teleportTo(wp)
                        end
                        local remaining = math.max(0, wp.delay - elapsed)
                        setStatus(string.format(
                            "WP %d/%d: %s · lanjut dalam %s",
                            i, #waypoints, wp.name, fmtDuration(math.ceil(remaining))
                        ))
                        local step = math.min(0.25, math.max(0.05, remaining))
                        task.wait(step)
                        elapsed += step
                    end
                end
                if not alive() then break end

                if i >= #waypoints then
                    if loopEnabled then
                        i = 1
                    else
                        break
                    end
                else
                    i += 1
                end
            end
        end

        -- rute selesai sendiri (bukan dihentikan manual)
        if routeToken == token and routeRunning then
            routeRunning = false
            routeIndex = nil
            setStatus("Rute selesai")
            updateAllRows()
            refresh()
        end
    end)
end

local function toggleRoute()
    if routeRunning then
        stopRoute("Rute dihentikan")
    else
        startRoute()
    end
end

---------------------------------------------------------------------
-- RECORDER: LIST
---------------------------------------------------------------------
refreshRec = function()
    for _, child in ipairs(recList:GetChildren()) do
        if child:IsA("TextButton") then
            child:Destroy()
        end
    end

    for i, rec in ipairs(recordings) do
        local btn = make("TextButton", recList, {
            Size = UDim2.new(1, -6, 0, 30),
            LayoutOrder = i,
            BackgroundColor3 = (recSelected == i) and T.selected or T.panel2,
            Text = rec.name .. "  ·  " .. fmtDuration(rec.duration),
            TextColor3 = T.text,
            TextXAlignment = Enum.TextXAlignment.Left,
            Font = Enum.Font.Gotham,
            TextSize = 12,
            AutoButtonColor = false
        })
        corner(btn, 6)
        make("UIPadding", btn, {PaddingLeft = UDim.new(0, 8)})
        if recSelected == i then
            stroke(btn, T.accent, 1, 0.3)
        end

        btn.MouseButton1Click:Connect(function()
            recSelected = i
            setRecInfo("Dipilih: " .. rec.name)
            refreshRec()
        end)
    end
end

---------------------------------------------------------------------
-- RECORDER: MEREKAM
---------------------------------------------------------------------
local currentFrames = nil
local recElapsed, recLastSample, recJumpFlag = 0, 0, false
local recConn, recStateConn = nil, nil

local function sampleFrame(t)
    local root, hum = getAliveRoot(), getHumanoid()
    if not root or not hum or not currentFrames then return end

    table.insert(currentFrames, {
        t = t,
        cf = root.CFrame,
        move = hum.MoveDirection,   -- arah jalan (world space)
        jump = recJumpFlag,
        ws = hum.WalkSpeed
    })
    recJumpFlag = false
end

local function stopRecording(message)
    if not recording then return end
    recording = false

    if recConn then recConn:Disconnect() recConn = nil end
    if recStateConn then recStateConn:Disconnect() recStateConn = nil end

    -- sampel terakhir supaya ujung rekaman tepat
    if recElapsed - recLastSample > 0.02 then
        sampleFrame(recElapsed)
    end

    local frames = currentFrames
    currentFrames = nil

    if frames and #frames >= 2 then
        recCounter += 1
        local rec = {
            name = "Rekaman " .. recCounter,
            frames = frames,
            duration = frames[#frames].t
        }
        table.insert(recordings, rec)
        recSelected = #recordings
        setRecInfo((message or "Tersimpan") .. ": " .. rec.name .. " (" .. fmtDuration(rec.duration) .. ")")
        toast("Rekaman tersimpan: " .. rec.name, T.ok)
        scheduleSave()
    else
        setRecInfo("Rekaman terlalu pendek, dibuang")
    end

    setRecStatus("Idle")
    updateAllRows()
    refreshRec()
end

local function startRecording()
    if recording then return end
    if playing then
        toast("Hentikan replay dulu", T.warn)
        return
    end
    if routeRunning then
        toast("Hentikan rute waypoint dulu", T.warn)
        return
    end

    if autoRunning then
        toast("Hentikan Auto Grill/Cook dulu", T.warn)
        return
    end

    local hum = getHumanoid()
    if not getAliveRoot() or not hum then
        toast("Karakter tidak ditemukan", T.warn)
        return
    end

    recording = true
    currentFrames = {}
    recElapsed, recLastSample, recJumpFlag = 0, 0, false

    -- tandai lompatan lewat perubahan state Humanoid
    recStateConn = hum.StateChanged:Connect(function(_, newState)
        if newState == Enum.HumanoidStateType.Jumping then
            recJumpFlag = true
        end
    end)

    sampleFrame(0)
    updateAllRows()
    setRecInfo("Merekam pergerakan...")

    recConn = RunService.Heartbeat:Connect(function(dt)
        if not getAliveRoot() or not getHumanoid() then
            stopRecording("Karakter mati, rekaman disimpan")
            return
        end

        recElapsed += dt
        if recElapsed - recLastSample >= SAMPLE_INTERVAL then
            recLastSample = recElapsed
            sampleFrame(recElapsed)
            setRecStatus(string.format("● Merekam %s · %d titik", fmtDuration(recElapsed), #currentFrames))
        end
    end)
end

local function toggleRecording()
    if recording then
        stopRecording("Tersimpan")
    else
        startRecording()
    end
end

---------------------------------------------------------------------
-- RECORDER: REPLAY HIBRID
-- Humanoid:Move() + lompat mengikuti rekaman, lalu koreksi ke jalur:
--   * selisih kecil          -> Humanoid diarahkan (steer) kembali ke jalur
--   * selisih > CORRECT_DIST -> karakter di-snap ke posisi rekaman
---------------------------------------------------------------------
local PLAY_BIND = "NadiHubReplay"
local playBound = false
local savedHum, savedWS = nil, nil

local function unbindPlay()
    if playBound then
        playBound = false
        RunService:UnbindFromRenderStep(PLAY_BIND)
    end
end

local function stopPlayback(message)
    if not playing then return end
    playing = false
    paused = false
    playToken += 1
    unbindPlay()

    local hum = getHumanoid()
    if hum then
        hum:Move(Vector3.zero, false)
        if savedHum == hum and savedWS then
            hum.WalkSpeed = savedWS
        end
    end
    savedHum, savedWS = nil, nil

    setRecStatus(message or "Replay dihentikan")
    updateAllRows()
end

local function startPlayback()
    if playing then return end
    if recording then
        toast("Hentikan rekaman dulu", T.warn)
        return
    end
    if routeRunning then
        toast("Hentikan rute waypoint dulu", T.warn)
        return
    end

    if autoRunning then
        toast("Hentikan Auto Grill/Cook dulu", T.warn)
        return
    end

    local rec = recSelected and recordings[recSelected]
    if not rec then
        toast("Pilih rekaman dulu (tab Record)", T.warn)
        setRecInfo("Pilih rekaman dulu")
        return
    end

    playing = true
    paused = false
    playToken += 1
    local token = playToken
    updateAllRows()

    local frames = rec.frames
    local total = #frames
    local duration = rec.duration
    local idx, elapsed = 1, 0
    local state = "run"          -- "run" | "wait" | "gap"
    local timer = 0
    local firstRun = true

    -- siapkan awal putaran: teleport ke titik awal, atau mulai dari titik terdekat
    local function beginRun()
        local root = getAliveRoot()
        if not root then return false end

        idx, elapsed = 1, 0

        if startMode == "nearest" and firstRun then
            local best, bestDist = 1, math.huge
            local p = root.Position
            for i, f in ipairs(frames) do
                local d = (f.cf.Position - p).Magnitude
                if d < bestDist then
                    best, bestDist = i, d
                end
            end
            idx, elapsed = best, frames[best].t
        else
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            root.CFrame = frames[1].cf
        end

        firstRun = false
        return true
    end

    if not beginRun() then
        state = "wait"
        timer = 0.5
    end

    setRecInfo("Replay: " .. rec.name)

    local function step(dt)
        if not playing or playToken ~= token then return end

        local root, hum = getAliveRoot(), getHumanoid()

        -- karakter mati
        if not root or not hum then
            if replayLoop then
                state = "wait"
                timer = 0.5
                setRecStatus("Karakter mati, menunggu respawn...")
            else
                stopPlayback("Karakter mati, replay berhenti")
            end
            return
        end

        -- tunggu karakter baru stabil, lalu mulai dari awal
        if state == "wait" then
            timer -= dt
            if timer <= 0 then
                if beginRun() then
                    state = "run"
                else
                    timer = 0.5
                end
            end
            return
        end

        -- jeda antar putaran
        if state == "gap" then
            hum:Move(Vector3.zero, false)
            timer -= dt
            setRecStatus(string.format("Loop: mulai lagi dalam %s", fmtDuration(math.ceil(math.max(timer, 0)))))
            if timer <= 0 then
                if beginRun() then
                    state = "run"
                else
                    state = "wait"
                    timer = 0.5
                end
            end
            return
        end

        -- pause
        if paused then
            hum:Move(Vector3.zero, false)
            setRecStatus(string.format("⏸ Pause %s / %s", fmtDuration(elapsed), fmtDuration(duration)))
            return
        end

        -- simpan WalkSpeed asli supaya bisa dikembalikan
        if savedHum ~= hum then
            savedHum = hum
            savedWS = hum.WalkSpeed
        end

        -- majukan waktu & pointer frame
        elapsed += dt * replaySpeed
        local prev = idx
        while idx < total and frames[idx + 1].t <= elapsed do
            idx += 1
        end

        -- picu lompatan yang terlewati
        for k = prev + 1, idx do
            if frames[k].jump then
                hum.Jump = true
            end
        end

        -- selesai satu putaran
        if idx >= total or elapsed >= duration then
            hum:Move(Vector3.zero, false)
            if replayLoop then
                state = "gap"
                timer = LOOP_GAP
            else
                stopPlayback("Replay selesai")
            end
            return
        end

        local a, b = frames[idx], frames[idx + 1]
        local span = b.t - a.t
        local alpha = (span > 0) and math.clamp((elapsed - a.t) / span, 0, 1) or 0
        local targetCF = a.cf:Lerp(b.cf, alpha)

        -- sesuaikan kecepatan jalan dengan rekaman dan speed replay
        local ws = a.ws * replaySpeed
        if hum.WalkSpeed ~= ws then
            hum.WalkSpeed = ws
        end

        local err = targetCF.Position - root.Position
        if err.Magnitude > CORRECT_DIST then
            -- terlalu jauh melenceng: snap ke jalur rekaman
            root.AssemblyLinearVelocity = Vector3.zero
            root.CFrame = targetCF
        else
            -- gerak lewat Humanoid + sedikit arahan kembali ke jalur
            local dir = a.move
            local flat = Vector3.new(err.X, 0, err.Z)
            if flat.Magnitude > 1 then
                dir = dir + flat * STEER_GAIN
            end
            if dir.Magnitude > 1 then
                dir = dir.Unit
            end
            hum:Move(dir, false)
        end

        setRecStatus(string.format("▶ %s / %s · %gx", fmtDuration(elapsed), fmtDuration(duration), replaySpeed))
    end

    -- prioritas tepat setelah kontrol bawaan Roblox, supaya Move() kita tidak ditimpa
    playBound = true
    RunService:BindToRenderStep(PLAY_BIND, Enum.RenderPriority.Input.Value + 1, step)
end

local function togglePlayback()
    if playing then
        stopPlayback("Replay dihentikan")
    else
        startPlayback()
    end
end

speedBox.FocusLost:Connect(function()
    local text = string.lower((tostring(speedBox.Text):gsub("[%sx]", "")))
    local value = tonumber(text)
    if value and value == value then
        replaySpeed = math.clamp(value, MIN_SPEED, MAX_SPEED)
        setRecInfo(string.format("Speed replay: %gx", replaySpeed))
    else
        setRecInfo(string.format("Speed tidak valid (%g - %g)", MIN_SPEED, MAX_SPEED))
    end
    speedBox.Text = string.format("%gx", replaySpeed)
    scheduleSave()
end)

recRenameBtn.MouseButton1Click:Connect(function()
    if not recSelected or not recordings[recSelected] then
        setRecInfo("Pilih rekaman dulu")
        return
    end
    local rec = recordings[recSelected]
    promptRename(pages.rec, rec.name, function(text)
        if text ~= "" then
            rec.name = text
            setRecInfo("Dipilih: " .. rec.name)
            scheduleSave()
        end
        refreshRec()
    end)
end)

recDeleteBtn.MouseButton1Click:Connect(function()
    if not recSelected or not recordings[recSelected] then
        setRecInfo("Pilih rekaman dulu")
        return
    end
    if playing then
        stopPlayback("Replay dihentikan")
    end
    table.remove(recordings, recSelected)
    recSelected = nil
    setRecInfo("Rekaman dihapus")
    refreshRec()
    scheduleSave()
end)

---------------------------------------------------------------------
-- WINDOW CONTROLS: MINIMIZE / MAXIMIZE / CLOSE
---------------------------------------------------------------------
local function applyMode(newMode)
    mode = newMode

    if mode == "min" then
        -- Ikon memakai posisi floating terakhir; posisi awalnya top-center.
        body.Visible = false
        main.Visible = false
        miniIcon.Visible = true
        minBtn.Text = "▢"
        return
    end

    miniIcon.Visible = false
    main.Visible = true
    body.Visible = true
    minBtn.Text = "–"

    local targetSize = (mode == "max") and MAX_SIZE or NORMAL_SIZE

    -- jaga panel tetap di dalam layar setelah ukurannya berubah
    local targetPos = main.Position
    do
        local v = viewportSize()
        local w = targetSize.X.Offset * L.skala
        local h = targetSize.Y.Offset * L.skala
        local x, y = targetPos.X.Offset, targetPos.Y.Offset
        if L.mode == "sempit" then
            x = math.floor((v.X - w) / 2)
            y = math.floor((v.Y - h) / 2)
        end
        targetPos = UDim2.fromOffset(
            math.clamp(x, 0, math.max(0, v.X - w)),
            math.clamp(y, 0, math.max(0, v.Y - h))
        )
    end

    local tween = TweenService:Create(
        main,
        TweenInfo.new(animEnabled and 0.2 or 0, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
        {Size = targetSize, Position = targetPos}
    )
    tween.Completed:Connect(function()
        if mode ~= "min" then
            refresh()
            refreshRec()
        end
    end)
    tween:Play()
end

-- Minimize mengubah window menjadi satu ikon; klik ikon untuk membuka kembali.
local function toggleMinimize()
    if mode == "min" then
        applyMode("normal")
    else
        applyMode("min")
    end
end

minBtn.MouseButton1Click:Connect(toggleMinimize)

-- Ikon dapat di-drag dengan mouse maupun touch. Batas drag mengikuti tepi fisik layar,
-- bukan area aman ScreenGui, sehingga bagian atas dan bawah tidak menyisakan celah.
;(function()
    local iconDragging = false
    local iconMoved = false
    local iconDragStart
    local iconStartPos
    local iconActiveInput
    local guiService = game:GetService("GuiService")

    local function getIconBounds()
        local cam = workspace.CurrentCamera
        local view = cam and cam.ViewportSize or Vector2.new(1280, 720)
        local topLeftInset = guiService:GetGuiInset()
        local width = miniIcon.AbsoluteSize.X
        local height = miniIcon.AbsoluteSize.Y
        -- ScreenGui memakai inset Roblox; offset negatif mengompensasi inset atas/kiri.
        return -topLeftInset.X,
            -topLeftInset.Y,
            math.max(-topLeftInset.X, view.X - width - topLeftInset.X),
            math.max(-topLeftInset.Y, view.Y - height - topLeftInset.Y)
    end

    -- Default benar-benar menempel pada tepi atas dan tepat di tengah layar.
    do
        local _, minY = getIconBounds()
        local cam = workspace.CurrentCamera
        local view = cam and cam.ViewportSize or Vector2.new(1280, 720)
        local inset = guiService:GetGuiInset()
        miniIcon.Position = UDim2.fromOffset(
            math.floor((view.X - miniIcon.AbsoluteSize.X) / 2 - inset.X),
            minY
        )
    end

    miniIcon.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            iconDragging = true
            iconMoved = false
            iconDragStart = input.Position
            iconStartPos = miniIcon.Position
            iconActiveInput = input
        end
    end)

    table.insert(connections, UIS.InputChanged:Connect(function(input)
        if not iconDragging then return end
        local isMouseMove = input.UserInputType == Enum.UserInputType.MouseMovement
        local isTouchMove = input.UserInputType == Enum.UserInputType.Touch
            and iconActiveInput == input
        if not isMouseMove and not isTouchMove then return end

        local delta = input.Position - iconDragStart
        if math.abs(delta.X) + math.abs(delta.Y) > 6 then
            iconMoved = true
        end
        if iconMoved then
            local minX, minY, maxX, maxY = getIconBounds()
            local x = math.clamp(iconStartPos.X.Offset + delta.X, minX, maxX)
            local y = math.clamp(iconStartPos.Y.Offset + delta.Y, minY, maxY)
            miniIcon.Position = UDim2.fromOffset(x, y)
        end
    end))

    table.insert(connections, UIS.InputEnded:Connect(function(input)
        if iconDragging and (
            input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch
        ) then
            iconDragging = false
            iconActiveInput = nil
        end
    end))

    miniIcon.MouseButton1Click:Connect(function()
        if iconMoved then
            iconMoved = false
            return
        end
        if mode == "min" then
            applyMode("normal")
        end
    end)
end)()

-- maximize: toggle antara maximize dan normal (kalau sedang minimize -> normal)
maxBtn.MouseButton1Click:Connect(function()
    if mode == "normal" then
        applyMode("max")
    else
        applyMode("normal")
    end
end)

-- close / re-execute: hentikan semuanya, simpan, putus koneksi, hapus GUI
local function shutdownHub()
    if X.dead then return end

    routeRunning = false
    routeToken += 1
    stopRecording("Tersimpan")
    stopPlayback("")
    if stopAuto then stopAuto("") end
    if saveNow then pcall(saveNow) end
    -- sesudah disimpan terakhir kali, instance ini tidak boleh menulis file lagi
    X.dead = true
    for _, c in ipairs(connections) do
        pcall(function() c:Disconnect() end)
    end
    pcall(function() gui:Destroy() end)
    for _, name in ipairs({"NadiHubFishBar", "NadiHubMiniIcon"}) do
        local o = playerGui:FindFirstChild(name)
        if o then pcall(function() o:Destroy() end) end
    end
end
runtimeEnv.__ARCHHUB_SHUTDOWN = shutdownHub
closeBtn.MouseButton1Click:Connect(shutdownHub)

---------------------------------------------------------------------
-- FITUR + HOTKEY KUSTOM
---------------------------------------------------------------------
local features = {}
local featureById = {}
local listening = nil            -- {def = ...} saat menunggu tombol hotkey baru
local rowUpdaters = {}

local function addFeature(def)
    def.order = #features + 1
    def.defaultKey = def.key
    def.pinned = false
    table.insert(features, def)
    featureById[def.id] = def
end

-- Route: fitur Auto Route dihapus dari menu (permintaan user). Fungsi intinya dibiarkan tanpa tombol/hotkey.


-- Settings
addFeature({
    id = "minimize", name = "Minimize Window", page = "settings", kind = "action",
    key = Enum.KeyCode.B, hotkeyUtama = true,
    run = toggleMinimize
})
addFeature({
    id = "savePos", name = "Simpan Posisi Sekarang", page = "wp", kind = "action",
    key = Enum.KeyCode.V, hotkeyUtama = true,
    run = function() X.simpanPosisiSekarang() end
})
addFeature({
    id = "teleportSel", name = "Teleport ke Waypoint Terpilih", page = "settings", kind = "action",
    key = Enum.KeyCode.T, hotkeyUtama = true,
    run = function()
        if not selected or not waypoints[selected] then
            toast("Pilih waypoint dulu", T.warn)
            return
        end
        teleportTo(waypoints[selected])
    end
})
addFeature({
    id = "animations", name = "UI Animations", page = "settings", kind = "toggle",
    key = nil,
    get = function() return animEnabled end,
    run = function()
        animEnabled = not animEnabled
        toast(animEnabled and "Animasi UI: ON" or "Animasi UI: OFF (hemat performa)", T.muted)
        scheduleSave()
    end
})

-- Anti AFK
-- Roblox mengeluarkan player yang idle ~20 menit. player.Idled terpicu sekitar
-- 2 menit idle; kita balas dengan input virtual agar timer idle direset.
;(function()
    local VirtualUser = game:GetService("VirtualUser")
    local ANTI_AFK_INTERVAL = 300 -- detik; pulse cadangan tiap 5 menit

    local function antiAfkPulse()
        local ok = pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new(0, 0))
        end)
        return ok
    end

    table.insert(connections, player.Idled:Connect(function()
        if not antiAfkEnabled then return end
        if antiAfkPulse() then
            toast("Anti AFK: timer idle direset", T.ok)
        end
    end))

    task.spawn(function()
        while gui.Parent do
            task.wait(ANTI_AFK_INTERVAL)
            if not gui.Parent then break end
            if antiAfkEnabled then
                antiAfkPulse()
            end
        end
    end)

    addFeature({
        id = "antiAfk", name = "Anti AFK", page = "settings", kind = "toggle",
        key = nil,
        get = function() return antiAfkEnabled end,
        run = function()
            antiAfkEnabled = not antiAfkEnabled
            toast(antiAfkEnabled and "Anti AFK: ON" or "Anti AFK: OFF", antiAfkEnabled and T.ok or T.warn)
            scheduleSave()
        end
    })
end)()

addFeature({
    id = "copyMapInfo", name = "Salin Info Map", page = "settings", kind = "action", rowOrder = 92,
    key = nil,
    run = function()
        local text = string.format("%s | PlaceId %d | GameId %d", X.mapName(), X.mapInfo.placeId, X.mapInfo.gameId)
        local clip = (type(setclipboard) == "function" and setclipboard)
            or (type(toclipboard) == "function" and toclipboard) or nil
        if clip and pcall(clip, text) then
            toast("Disalin: " .. text, T.ok)
        else
            toast(text, T.accent)
        end
    end
})

---------------------------------------------------------------------
-- KLIK GUI (helper bersama)
-- Dipakai oleh Auto Grill/Cook, Auto Pet, Favorite Ikan, Crate, dan
-- Machine Rod. Diletakkan terpisah supaya paket Sederhana (tanpa Auto
-- Grill & Cook) tetap punya fungsi klik tombol GUI.
---------------------------------------------------------------------
;(function()
    local GuiService = game:GetService("GuiService")
    local VirtualInputManager = nil
    pcall(function()
        VirtualInputManager = game:GetService("VirtualInputManager")
    end)
    local clickButton, resolveClickMode
    do
    -- cara menekan tombol:
    --   Virtual = klik mouse virtual di tengah tombol (paling mirip input asli)
    --   Koneksi = menjalankan fungsi event tombol lewat getconnections
    --   Auto    = Virtual untuk executor yang getconnections-nya lemah (Xeno), selain itu Koneksi
    resolveClickMode = function()
        local mode = autoCfg.clickMode
        if mode ~= "Auto" then return mode end

        local name = ""
        if type(identifyexecutor) == "function" then
            local ok, n = pcall(identifyexecutor)
            if ok and type(n) == "string" then name = string.lower(n) end
        end
        -- Auto (config lama) = Koneksi: tombol ditekan dengan memanggil fungsinya, tanpa klik
        return "Koneksi"
    end

    -- geser daftar scroll supaya tombol terlihat sebelum diklik virtual
    local function scrollIntoView(btn)
        local o = btn.Parent
        while o do
            if o:IsA("ScrollingFrame") then
                local top = btn.AbsolutePosition.Y - o.AbsolutePosition.Y
                local bottom = top + btn.AbsoluteSize.Y
                if top < 0 or bottom > o.AbsoluteSize.Y then
                    local target = o.CanvasPosition.Y + top - (o.AbsoluteSize.Y - btn.AbsoluteSize.Y) / 2
                    o.CanvasPosition = Vector2.new(o.CanvasPosition.X, math.max(target, 0))
                    task.wait(0.2)
                end
            end
            o = o.Parent
        end
    end

    local function virtualClick(btn)
        if not VirtualInputManager then return false end
        scrollIntoView(btn)

        -- AbsolutePosition selalu dihitung dari bawah top bar (juga untuk ScreenGui
        -- IgnoreGuiInset), sedangkan VirtualInputManager memakai koordinat layar penuh.
        -- Terbukti dari diagnosa: klik BELI hanya masuk kalau ditambah GuiInset.
        local center = btn.AbsolutePosition + btn.AbsoluteSize / 2 + GuiService:GetGuiInset()

        -- panel NadiHub (DisplayOrder lebih tinggi) bisa menutupi tombol game, terutama
        -- di jendela kecil -> klik virtual kena panel. Sembunyikan sebentar saat klik.
        local hidden = false
        if gui and gui.Enabled then
            local raw = btn.AbsolutePosition + btn.AbsoluteSize / 2
            for _, f in ipairs({main, miniIcon}) do
                if f and f.Visible then
                    local p, sz = f.AbsolutePosition, f.AbsoluteSize
                    if raw.X >= p.X - 4 and raw.X <= p.X + sz.X + 4 and raw.Y >= p.Y - 4 and raw.Y <= p.Y + sz.Y + 4 then
                        hidden = true
                    end
                end
            end
            if hidden then
                gui.Enabled = false
                task.wait(0.05)
            end
        end

        local okV = pcall(function()
            VirtualInputManager:SendMouseButtonEvent(center.X, center.Y, 0, true, game, 0)
            task.wait(0.08)
            VirtualInputManager:SendMouseButtonEvent(center.X, center.Y, 0, false, game, 0)
        end)
        if hidden then
            task.wait(0.05)
            gui.Enabled = true
        end
        return okV
    end

    local function connectionClick(btn)
        if type(getconnections) ~= "function" then return false end

        for _, signalName in ipairs({"MouseButton1Click", "Activated"}) do
            local okC, conns = pcall(getconnections, btn[signalName])
            if okC and type(conns) == "table" and #conns > 0 then
                local fired = false
                for _, conn in ipairs(conns) do
                    if conn.Enabled ~= false then
                        local okF = pcall(function() conn:Fire() end)
                        if not okF and type(conn.Function) == "function" then
                            okF = pcall(conn.Function)
                        end
                        fired = fired or okF
                    end
                end
                if fired then return true end
            end
        end
        return false
    end

    clickButton = function(btn, virtualOnly)
        if not btn or not btn.Parent or not btn:IsA("GuiButton") then return false end

        if virtualOnly or resolveClickMode() == "Virtual" then
            if virtualClick(btn) then return true end
            return connectionClick(btn)
        end

        -- mode Koneksi: hanya panggil fungsi tombol, tidak ada klik mouse
        return connectionClick(btn)
    end
    X.uiClick, X.uiConnClick = clickButton, connectionClick
    X.clickMode = resolveClickMode
    -- klik virtual cepat (tanpa scroll/sembunyi panel) untuk tombol yang butuh tepat waktu
    X.fastVirtualClick = function(btn)
        if not (VirtualInputManager and btn and btn.Parent) then return false end
        local c = btn.AbsolutePosition + btn.AbsoluteSize / 2 + GuiService:GetGuiInset()
        local ok = pcall(function()
            VirtualInputManager:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 0)
        end)
        if ok then
            task.delay(0.03, function()
                pcall(function() VirtualInputManager:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 0) end)
            end)
        end
        return ok
    end

    ---------------------------------------------------------------
    -- KLIK TERVERIFIKASI: coba beberapa cara sampai efeknya benar-benar terjadi.
    -- Tombol game kadang punya koneksi MouseButton1Click yang hanya memutar suara,
    -- atau popup masih beranimasi (posisi bergeser) sehingga klik virtual meleset.
    -- Cara yang berhasil diingat per jenis tombol.
    ---------------------------------------------------------------
    local function fireConns(btn, signalName)
        if type(getconnections) ~= "function" then return false end
        local okS, sig = pcall(function() return btn[signalName] end)
        if not okS or not sig then return false end
        local okC, conns = pcall(getconnections, sig)
        if not okC or type(conns) ~= "table" or #conns == 0 then return false end
        local fired = false
        for _, conn in ipairs(conns) do
            if conn.Enabled ~= false then
                local okF = pcall(function() conn:Fire() end)
                if not okF and type(conn.Function) == "function" then okF = pcall(conn.Function) end
                fired = fired or okF
            end
        end
        return fired
    end
    -- dipakai Mancing Cepat (tombol AUTO game) dan Favorite Ikan
    X.fireSignal = fireConns

    local function waitStable(btn, maxWait)
        local t0 = os.clock()
        local lastP, lastS = btn.AbsolutePosition, btn.AbsoluteSize
        while os.clock() - t0 < (maxWait or 0.8) do
            task.wait(0.08)
            if not btn.Parent then return false end
            local p, sz = btn.AbsolutePosition, btn.AbsoluteSize
            if (p - lastP).Magnitude < 0.5 and (sz - lastS).Magnitude < 0.5 then return true end
            lastP, lastS = p, sz
        end
        return true
    end

    local ROBUST = {
        {name = "virtual", fn = function(b) waitStable(b) return virtualClick(b) end},
        {name = "Activated", fn = function(b) return fireConns(b, "Activated") end},
        {name = "MouseButton1Click", fn = function(b) return fireConns(b, "MouseButton1Click") end},
        {name = "firesignal", fn = function(b)
            if type(firesignal) ~= "function" then return false end
            local ok1 = pcall(firesignal, b.MouseButton1Click)
            local ok2 = pcall(firesignal, b.Activated)
            return ok1 or ok2
        end},
        {name = "Down/Up", fn = function(b)
            local a = fireConns(b, "MouseButton1Down")
            local c = fireConns(b, "MouseButton1Up")
            return a or c
        end},
    }
    local robustPref = {}

    -- getBtn(): tombol terkini · done(): efek sudah terjadi · return ok, namaCara
    X.robustClick = function(kind, getBtn, done, isAlive, timeout)
        local function alive() return not isAlive or isAlive() end
        local okD, d0 = pcall(done)
        if okD and d0 then return true, "sudah" end
        local order = {}
        local virtualMode = resolveClickMode() == "Virtual"
        if robustPref[kind] and (virtualMode or robustPref[kind] ~= 1) then table.insert(order, robustPref[kind]) end
        -- urutan awal mengikuti Metode Klik
        -- mode Virtual (mis. Xeno): getconnections hanya mengembalikan koneksi palsu
        -- (CoreGui Locales) -> klik virtual diulang dulu baru cara lain.
        local first = virtualMode and {1, 1, 2, 3, 4, 5} or {2, 3, 4, 5}
        for _, i in ipairs(first) do
            if i ~= robustPref[kind] or i == 1 then table.insert(order, i) end
        end
        for _, i in ipairs(order) do
            if not alive() then return false, "dihentikan" end
            local btn = getBtn()
            if not (btn and btn.Parent and btn:IsA("GuiButton")) then
                local okD2, d2 = pcall(done)
                return okD2 and d2 or false, "tombol hilang"
            end
            local okF, fired = pcall(ROBUST[i].fn, btn)
            if okF and fired then
                local t0 = os.clock()
                while os.clock() - t0 < (timeout or 1.6) do
                    if not alive() then return false, "dihentikan" end
                    local okC, r = pcall(done)
                    if okC and r then
                        robustPref[kind] = i
                        return true, ROBUST[i].name
                    end
                    task.wait(0.05)
                end
            end
        end
        local okE, e = pcall(done)
        return okE and e or false, "semua cara gagal"
    end

    end -- blok klik
end)()




---------------------------------------------------------------------
-- NOTIFIKASI LUCK SERVER
-- Membaca angka "Luck server" (atribut game atau label di menu Statistik)
-- dan memberi notifikasi saat mencapai ambang (default x10.000.000).
-- Hanya membaca; tidak mengubah luck. Webhook Discord opsional (ke HP).
---------------------------------------------------------------------
;(function()
    local luckOn = false
    local luckToken = 0
    local lastValue, lastSource = nil, nil
    local notified = false

    local function setLuckStatus(text)
        if X.luckStatusLbl then X.luckStatusLbl.Text = text end
    end

    local function fmtNum(n)
        local s = tostring(math.floor(n))
        local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
        return (out:gsub("^%.", ""))
    end

    -- "x10,000,000" / "10.000.000x" / "x10M" / "10jt" -> 10000000
    local function parseLuck(text)
        if type(text) ~= "string" then return nil end
        local t = string.lower(text):gsub("<[^>]->", ""):gsub("%s", "")
        local num, suf = t:match("([%d%.,]+)([kmbt]?[a-z]*)")
        if not num then return nil end
        local digits = num:gsub("[%.,]", "")
        local v
        if suf == "" or suf == "x" then
            v = tonumber(digits)
        else
            local dec = tonumber((num:gsub(",", "."))) or tonumber(digits)
            local mult = ({k = 1e3, rb = 1e3, m = 1e6, jt = 1e6, b = 1e9, t = 1e12})[suf]
                or ({k = 1e3, m = 1e6, b = 1e9, t = 1e12})[suf:sub(1, 1)]
            v = dec and mult and dec * mult or tonumber(digits)
        end
        return v
    end

    local function readAttr(inst)
        if not inst then return nil end
        local ok, attrs = pcall(function() return inst:GetAttributes() end)
        if not ok or type(attrs) ~= "table" then return nil end
        for name, val in pairs(attrs) do
            local n = string.lower(name)
            if string.find(n, "luck", 1, true) and (string.find(n, "server", 1, true) or string.find(n, "global", 1, true)) then
                local v = type(val) == "number" and val or parseLuck(tostring(val))
                if v then return v, inst.Name .. "@" .. name end
            end
        end
        return nil
    end

    local function readFromAttributes()
        local RS = game:GetService("ReplicatedStorage")
        for _, inst in ipairs({workspace, RS, player, game:GetService("Lighting")}) do
            local v, src = readAttr(inst)
            if v then return v, src end
        end
        for _, inst in ipairs(RS:GetChildren()) do
            if inst:IsA("Folder") or inst:IsA("Configuration") then
                local v, src = readAttr(inst)
                if v then return v, src end
            end
            if inst:IsA("ValueBase") then
                local n = string.lower(inst.Name)
                if string.find(n, "luck", 1, true) and string.find(n, "server", 1, true) then
                    local v = tonumber(inst.Value) or parseLuck(tostring(inst.Value))
                    if v then return v, inst.Name end
                end
            end
        end
        return nil
    end

    -- label "Luck server" di menu Statistik; nilai = label lain di kartu yang sama.
    -- Bisa ada beberapa label "Luck server" (HUD lain / template tersembunyi), jadi semua
    -- kandidat dikumpulkan lalu dipilih: yang terlihat > teks berawalan "x" > angka terbesar.

    local function isShown(obj)
        local o = obj
        while o and o ~= game do
            if o:IsA("GuiObject") and not o.Visible then return false end
            if o:IsA("LayerCollector") then return o.Enabled end
            o = o.Parent
        end
        return true
    end

    local function fullPath(o)
        local ok, n = pcall(function() return o:GetFullName() end)
        return ok and n or tostring(o)
    end

    local function collectGui()
        local list = {}
        local pg = player:FindFirstChild("PlayerGui")
        if not pg then return list end
        for _, d in ipairs(pg:GetDescendants()) do
            if d:IsA("TextLabel") and not d:IsDescendantOf(gui) then
                local txt = string.lower(d.Text or "")
                if txt:find("luck server", 1, true) or txt:find("server luck", 1, true) then
                    local card = d.Parent
                    local found = nil
                    local function better(a, b)
                        if not b then return true end
                        if a.shown ~= b.shown then return a.shown end
                        if a.xPrefix ~= b.xPrefix then return a.xPrefix end
                        return a.value > b.value
                    end
                    for _ = 1, 2 do
                        if not card or found then break end
                        for _, c in ipairs(card:GetDescendants()) do
                            if c ~= d and (c:IsA("TextLabel") or c:IsA("TextBox")) then
                                local t = c.Text or ""
                                local v = parseLuck(t)
                                if v and v >= 1 then
                                    local cand = {label = d, valueLbl = c, value = v, text = t,
                                        shown = isShown(c),
                                        xPrefix = string.match(string.lower(t), "^%s*x%s*%d") ~= nil}
                                    if better(cand, found) then found = cand end
                                end
                            end
                        end
                        card = card.Parent
                    end
                    if found then table.insert(list, found) end
                end
            end
        end
        return list
    end

    local function findPath(root, ...)
        local o = root
        for _, n in ipairs({...}) do
            o = o and o:FindFirstChild(n)
        end
        return o
    end

    -- sumber pasti (hasil scan): menu Statistik & Luck Generator. Toko item luck diabaikan.
    local function readFromGui()
        local pg = player:FindFirstChild("PlayerGui")
        if not pg then return nil end
        local statVal = findPath(pg, "UnifiedMenu", "MainFrame", "StatistikPage", "LuckGrid", "ServerBonus", "Value")
        local statV = statVal and statVal:IsA("GuiObject") and parseLuck(statVal.Text)
        if statV and isShown(statVal) then return statV, "menu Statistik" end

        local multLbl = findPath(pg, "LuckGeneratorGui", "MainFrame", "StatusFrame", "MultiplierLabel")
        if multLbl and multLbl:IsA("GuiObject") then
            local t = string.lower(multLbl.Text or "")
            local after = t:match("x%s*([%d%.,]+[kmbt]?[a-z]*)")
            local v = after and parseLuck(after)
            if v then return v, "Luck Generator" end
            if not t:find("%d") then return 1, "Luck Generator (tidak aktif)" end
        end

        if statV then return statV, "menu Statistik (terakhir dibuka)" end

        -- cadangan umum: hanya label yang sedang terlihat, bukan di toko
        for _, c in ipairs(collectGui()) do
            if c.shown and not fullPath(c.label):find("Shop", 1, true) then
                return c.value, "label: " .. c.label.Name
            end
        end
        return nil
    end

    local function readLuck()
        local ok, v, src = pcall(readFromAttributes)
        if ok and v then return v, src end
        ok, v, src = pcall(readFromGui)
        if ok and v then return v, src end
        return nil
    end

    local function httpRequest(opts)
        local fn = (syn and syn.request) or (http and http.request) or http_request or request or (fluxus and fluxus.request)
        if type(fn) ~= "function" then return false, "executor tidak punya fungsi request" end
        local ok, res = pcall(fn, opts)
        if not ok then return false, tostring(res) end
        local code = type(res) == "table" and (res.StatusCode or res.Status) or 0
        return (tonumber(code) or 0) < 300, "HTTP " .. tostring(code)
    end

    local function sendNotif(title, text)
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = title, Text = text, Duration = 15
            })
        end)
        pcall(function()
            local s = Instance.new("Sound")
            s.SoundId = "rbxasset://sounds/electronicpingshort.wav"
            s.Volume = 1
            s.Parent = gui
            s:Play()
            task.delay(3, function() pcall(function() s:Destroy() end) end)
        end)
        toast(title .. " · " .. text, T.ok)
        local url = X.luckCfg.webhook or ""
        if url ~= "" then
            task.spawn(function()
                local body = HttpService:JSONEncode({
                    content = string.format("**%s**\n%s\nServer JobId: `%s`", title, text, tostring(game.JobId))
                })
                local ok, msg = httpRequest({
                    Url = url, Method = "POST",
                    Headers = {["Content-Type"] = "application/json"},
                    Body = body
                })
                if not ok then toast("Webhook gagal: " .. tostring(msg), T.warn) end
            end)
        end
    end

    -- Combo: Auto Teleport Event Amethyst ikut luck server
    local belowCount = 0
    local function linkEvent(v, thr)
        if not X.luckCfg.linkEvent then return nil end
        local def = featureById["eventTeleport"]
        if not def then return nil end
        local on = def.get()
        if v >= thr then
            belowCount = 0
            if not on then
                def.run()
                updateAllRows()
                if def.get() then
                    toast("Luck x" .. fmtNum(v) .. " -> Auto Teleport Event: ON", T.ok)
                    return "Auto Event dinyalakan"
                end
                return "Auto Event gagal dinyalakan (cek map/Spot Event)"
            end
            return "Auto Event ON"
        else
            belowCount += 1
            -- dimatikan setelah 2x cek berturut-turut di bawah ambang (hindari salah baca sesaat)
            if on and belowCount >= 2 then
                if X.eventReturnHome then
                    local r, why = X.eventReturnHome()
                    if r == "busy" then
                        return "Luck turun · menunggu (" .. tostring(why) .. ") sebelum pulang"
                    end
                end
                def.run()
                updateAllRows()
                toast("Luck turun ke x" .. fmtNum(v) .. " -> Auto Teleport Event: OFF", T.muted)
                return "Auto Event dimatikan, karakter dipulangkan"
            end
            return on and "Auto Event ON (cek ulang sebelum dimatikan)" or "Auto Event OFF"
        end
    end

    local function loopActive() return luckOn or X.luckCfg.linkEvent end
    local loopRunning = false

    local function luckLoop(token)
        loopRunning = true
        while loopActive() and token == luckToken and gui.Parent do
            local v, src = readLuck()
            if v then
                lastValue, lastSource = v, src
                X.luckTerakhir = v   -- dipakai kartu di tab Beranda
                local thr = X.luckCfg.threshold
                local okL, linkMsg = pcall(linkEvent, v, thr)
                local tail = (okL and linkMsg) and ("\n" .. linkMsg) or ""
                if v >= thr then
                    if luckOn and not notified then
                        notified = true
                        sendNotif("LUCK SERVER x" .. fmtNum(v), "Sudah mencapai ambang x" .. fmtNum(thr) .. ". Ayo mancing!")
                    end
                    setLuckStatus(string.format("Luck server: x%s (>= x%s)%s · sumber: %s%s", fmtNum(v), fmtNum(thr),
                        luckOn and " · notif terkirim" or "", tostring(src), tail))
                else
                    notified = false
                    setLuckStatus(string.format("Luck server: x%s · menunggu x%s · sumber: %s%s", fmtNum(v), fmtNum(thr), tostring(src), tail))
                end
            else
                setLuckStatus("Luck server: belum terbaca. Buka menu Pengaturan -> Statistik sekali supaya angkanya bisa dibaca.")
            end
            local waitT = X.luckCfg.interval
            local t0 = os.clock()
            while os.clock() - t0 < waitT and loopActive() and token == luckToken do task.wait(0.5) end
        end
        if token == luckToken then loopRunning = false end
    end

    local function ensureLoop()
        if loopActive() and not loopRunning then
            luckToken += 1
            local token = luckToken
            task.spawn(function() luckLoop(token) end)
        end
    end

    addFeature({
        id = "luckNotif", name = "Notifikasi Luck Server", page = "notif", kind = "toggle", rowOrder = 102,
        key = nil,
        get = function() return luckOn end,
        run = function()
            luckOn = not luckOn
            X.luckCfg.enabled = luckOn
            if luckOn then
                notified = false
                ensureLoop()
                toast("Notifikasi Luck Server: ON", T.ok)
            else
                if not loopActive() then setLuckStatus("Luck server: OFF") end
                toast("Notifikasi Luck Server: OFF", T.muted)
            end
            scheduleSave()
        end
    })


    -- nyalakan lagi otomatis kalau terakhir disimpan ON
    task.defer(function()
        task.wait(2)
        if X.luckCfg.enabled and not luckOn then
            luckOn = true
            updateAllRows()
        end
        ensureLoop()
    end)
end)()


---------------------------------------------------------------------
-- FAVORITE IKAN (tas -> tab Ikan)
-- Membaca kartu ikan milik game (FishContent.FishCard.Face: FishName, FishWeight,
-- FishMutation, RarityPill.FishRarity, FavoriteButton ☆/⭐). Favorite / Unfavorite
-- dilakukan dengan menekan tombol bintang di kartu, sama seperti manual.
-- Saring tampilan & "favorit di atas" hanya mengubah tampilan di layarmu.
---------------------------------------------------------------------
;(function()
    local favToken = 0
    local favRunning = false

    local function setFishStatus(text)
        if X.fishStatusLbl then X.fishStatusLbl.Text = text end
    end

    local function fWait(sec, token)
        local t0 = os.clock()
        while os.clock() - t0 < sec do
            if token and token ~= favToken then return false end
            task.wait(0.05)
        end
        return true
    end

    local function fUntil(cond, timeout, token)
        local t0 = os.clock()
        while os.clock() - t0 < timeout do
            if token and token ~= favToken then return false end
            local ok, r = pcall(cond)
            if ok and r then return true end
            task.wait(0.05)
        end
        return false
    end

    local function shown(o)
        while o and o ~= game do
            if o:IsA("GuiObject") and not o.Visible then return false end
            if o:IsA("LayerCollector") then return o.Enabled end
            o = o.Parent
        end
        return o ~= nil
    end

    local function invFrame()
        local pg = player:FindFirstChild("PlayerGui")
        local g = pg and pg:FindFirstChild("CustomInventoryGui")
        return g and g:FindFirstChild("MainInventoryFrame"), g
    end

    local function fishContent()
        local mf = invFrame()
        local cf = mf and mf:FindFirstChild("ContentFrame")
        return cf and cf:FindFirstChild("FishContent")
    end

    local function fishTabOpen()
        local fc = fishContent()
        return fc ~= nil and shown(fc)
    end

    local function openFishTab(token)
        if fishTabOpen() then return true end
        local mf, g = invFrame()
        if not g then return false end
        if not (mf and shown(mf)) then
            local hb = g:FindFirstChild("HotbarFrame")
            local bag = hb and hb:FindFirstChild("BagButton")
            if bag then
                X.robustClick("bagOpen", function() return bag end,
                    function() local m = invFrame() return m ~= nil and shown(m) end,
                    function() return token == favToken end, 2)
            end
        end
        mf = invFrame()
        local tabs = mf and mf:FindFirstChild("TabsFrame")
        local holder = tabs and tabs:FindFirstChild("FishTabButtonHolder")
        local tb = holder and holder:FindFirstChild("FishTabButton")
        if tb then
            X.robustClick("fishTab", function() return tb end, fishTabOpen,
                function() return token == favToken end, 2)
        end
        return fUntil(fishTabOpen, 1, token)
    end

    -- data satu kartu
    local function readCard(card)
        local face = card:FindFirstChild("Face")
        if not face then return nil end
        local nameL = face:FindFirstChild("FishName")
        local wL = face:FindFirstChild("FishWeight")
        local mL = face:FindFirstChild("FishMutation")
        local fav = face:FindFirstChild("FavoriteButton")
        local rp = face:FindFirstChild("RarityPill")
        local rL = rp and rp:FindFirstChild("FishRarity")
        if not (nameL and fav) then return nil end
        local wText = (wL and wL.Text or ""):gsub(",", "")
        local num = tonumber(wText:match("([%d%.]+)")) or 0
        local low = string.lower(wText)
        if low:find("ton", 1, true) or low:match("[%d%.]+%s*t$") then num = num * 1000 end
        local mut = nil
        if mL and mL:IsA("TextLabel") and mL.Visible then
            local t = mL.Text:gsub("^%s+", ""):gsub("%s+$", "")
            local tl = string.lower(t)
            if t ~= "" and tl ~= "none" and tl ~= "-" and tl ~= "normal" then mut = t end
        end
        local favText = fav:IsA("TextButton") and fav.Text or ""
        return {
            card = card, face = face, favBtn = fav,
            name = nameL.Text, weight = num, mutation = mut,
            rarity = rL and rL.Text or "",
            fav = favText:find("⭐", 1, true) ~= nil or favText:find("★", 1, true) ~= nil,
            key = nameL.Text .. "|" .. (wL and wL.Text or "") .. "|" .. tostring(mut)
        }
    end

    local function isFav(info)
        local t = info.favBtn:IsA("TextButton") and info.favBtn.Text or ""
        return t:find("⭐", 1, true) ~= nil or t:find("★", 1, true) ~= nil
    end

    -- teks di kotak "Cari ikan / mutasi" milik game (tas -> tab Ikan)
    local function gameSearchText()
        local mf = invFrame()
        local cf = mf and mf:FindFirstChild("ContentFrame")
        local fb = cf and cf:FindFirstChild("FilterBar")
        local bg = fb and fb:FindFirstChild("SearchBg")
        local box = bg and bg:FindFirstChild("FishSearchBox")
        if box and box:IsA("TextBox") then return box.Text or "" end
        return ""
    end

    local function trim(t) return ((t or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

    local function matches(info)
        local c = X.fishCfg
        -- kolom Cari Nama di NadiHub; kalau kosong pakai kotak pencarian game
        local q = string.lower(trim(c.name))
        if q == "" then q = string.lower(trim(gameSearchText())) end
        if q ~= "" then
            local inName = string.find(string.lower(info.name), q, 1, true) ~= nil
            local inMut = info.mutation ~= nil and string.find(string.lower(info.mutation), q, 1, true) ~= nil
            if not (inName or inMut) then return false end
        end
        if c.mut == "Bermutasi" and not info.mutation then return false end
        if c.mut == "Tidak Bermutasi" and info.mutation then return false end
        if (c.minW or 0) > 0 and info.weight < c.minW then return false end
        if (c.maxW or 0) > 0 and info.weight > c.maxW then return false end
        return true
    end

    local function cards()
        local fc = fishContent()
        local list = {}
        if not fc then return list end
        for _, c in ipairs(fc:GetChildren()) do
            if c:IsA("GuiObject") and c.Name == "FishCard" then table.insert(list, c) end
        end
        return list
    end

    ---------------------------------------------------------------
    -- tampilan: saring kartu + favorit di atas (lokal saja)
    ---------------------------------------------------------------
    local function restoreView()
        for _, c in ipairs(cards()) do
            if c:GetAttribute("ArchHidden") then
                c:SetAttribute("ArchHidden", nil)
                c.Visible = true
            end
            local orig = c:GetAttribute("ArchOrigOrder")
            if orig ~= nil then
                c.LayoutOrder = orig
                c:SetAttribute("ArchOrigOrder", nil)
                c:SetAttribute("ArchSetOrder", nil)
            end
        end
    end

    local function applyView()
        local c = X.fishCfg
        for _, card in ipairs(cards()) do
            local info = readCard(card)
            if info then
                -- saring
                if c.filterView then
                    local ok = matches(info)
                    if not ok and card.Visible then
                        card:SetAttribute("ArchHidden", true)
                        card.Visible = false
                    elseif ok and card:GetAttribute("ArchHidden") then
                        card:SetAttribute("ArchHidden", nil)
                        card.Visible = true
                    end
                elseif card:GetAttribute("ArchHidden") then
                    card:SetAttribute("ArchHidden", nil)
                    card.Visible = true
                end
                -- favorit di atas
                if c.favTop then
                    local setO = card:GetAttribute("ArchSetOrder")
                    if setO == nil or card.LayoutOrder ~= setO then
                        card:SetAttribute("ArchOrigOrder", card.LayoutOrder)
                    end
                    local orig = card:GetAttribute("ArchOrigOrder") or 0
                    local want = info.fav and (orig - 10000000) or orig
                    if card.LayoutOrder ~= want then card.LayoutOrder = want end
                    card:SetAttribute("ArchSetOrder", want)
                elseif card:GetAttribute("ArchOrigOrder") ~= nil then
                    card.LayoutOrder = card:GetAttribute("ArchOrigOrder")
                    card:SetAttribute("ArchOrigOrder", nil)
                    card:SetAttribute("ArchSetOrder", nil)
                end
            end
        end
    end

    -- jalan terus di latar: hanya bekerja saat tab Ikan terbuka & salah satu opsi tampilan aktif
    task.spawn(function()
        local wasActive = false
        while gui.Parent do
            local active = X.fishCfg.filterView or X.fishCfg.favTop
            if active and fishTabOpen() then
                pcall(applyView)
                wasActive = true
            elseif wasActive and not active then
                pcall(restoreView)
                wasActive = false
            end
            task.wait(0.4)
        end
    end)

    ---------------------------------------------------------------
    -- FAVORITE ALL / UNFAVORITE ALL (hanya ikan yang lolos filter)
    ---------------------------------------------------------------
    -- Daftar ikan menyusun ulang sendiri tiap kali satu kartu di-fav/unfav
    -- (favorit naik ke atas), jadi menyusuri kartu sekali dari atas ke bawah
    -- selalu melewatkan kartu yang pindah. Karena itu: selalu ambil kartu
    -- teratas yang terlihat & belum sesuai, lalu ulangi dari atas sampai
    -- satu putaran penuh tidak mengubah apa pun.
    local function setFavAll(wantFav, token)
        if not openFishTab(token) then return false, "tab Ikan di tas tidak bisa dibuka" end
        local fc = fishContent()
        if not fc then return false, "daftar ikan tidak ditemukan" end
        local changed, failed = 0, 0
        local tries = {}          -- kartu yang gagal diklik: maks 2 percobaan
        local MAX_PASS = 30

        -- kartu ikan: anak langsung FishContent, atau di dalam bingkai gulir di bawahnya
        local function allCards()
            local list = cards()
            if #list > 0 then return list end
            for _, d in ipairs(fc:GetDescendants()) do
                if d:IsA("GuiObject") and d.Name == "FishCard" then table.insert(list, d) end
            end
            return list
        end

        -- bingkai yang benar-benar bisa digulir (FishContent sendiri atau induk kartu)
        local sc = nil
        if fc:IsA("ScrollingFrame") then
            sc = fc
        else
            local first = allCards()[1]
            local o = first and first.Parent
            while o and o ~= fc.Parent do
                if o:IsA("ScrollingFrame") then sc = o break end
                o = o.Parent
            end
            if not sc then
                for _, d in ipairs(fc:GetDescendants()) do
                    if d:IsA("ScrollingFrame") then sc = d break end
                end
            end
        end

        local function isScroll() return sc ~= nil end
        local function scrollTo(y)
            if sc then sc.CanvasPosition = Vector2.new(sc.CanvasPosition.X, math.max(0, y)) end
        end
        local function maxScroll()
            if not sc then return 0 end
            return math.max(0, sc.AbsoluteCanvasSize.Y - sc.AbsoluteWindowSize.Y)
        end
        -- klik virtual butuh kartu yang benar-benar terlihat di jendela daftar
        local function inView(card)
            if not sc then return true end
            local top = sc.AbsolutePosition.Y
            local bottom = top + sc.AbsoluteWindowSize.Y
            local cTop = card.AbsolutePosition.Y
            return (cTop + card.AbsoluteSize.Y) > top + 2 and cTop < bottom - 2
        end

        -- Urutan kerja mengikuti grid kartu supaya kartu target lain tidak bergeser:
        --   UNFAV: gulir ke paling bawah dulu, lalu baris paling bawah -> atas,
        --          tiap baris dari KANAN ke KIRI (favorit terakhir lebih dulu)
        --   FAV  : gulir ke paling atas dulu, lalu baris paling atas -> bawah,
        --          tiap baris dari KIRI ke KANAN (non-favorit pertama lebih dulu)
        local fromBottom = (wantFav == false)
        local ROW_TOL = 6   -- piksel; kartu dengan selisih Y sekecil ini dianggap satu baris

        local function better(x, y, bx, by)
            if by == nil then return true end
            if math.abs(y - by) > ROW_TOL then
                if fromBottom then return y > by else return y < by end
            end
            if fromBottom then return x > bx else return x < bx end
        end

        local function findTarget()
            local best, bx, by = nil, nil, nil
            for _, card in ipairs(allCards()) do
                if (shown(card) or card:GetAttribute("ArchHidden")) and inView(card)
                    and (tries[card] or 0) < 2 then
                    local info = readCard(card)
                    if info and matches(info) and isFav(info) ~= wantFav then
                        local p = card.AbsolutePosition
                        if better(p.X, p.Y, bx, by) then
                            best, bx, by = info, p.X, p.Y
                        end
                    end
                end
            end
            return best
        end

        local function stepScroll()
            -- true kalau masih bisa digulir ke arah kerja
            if not isScroll() then return false end
            local y, maxY = sc.CanvasPosition.Y, maxScroll()
            local step = math.max(100, sc.AbsoluteWindowSize.Y * 0.8)
            if fromBottom then
                if y <= 2 then return false end
                scrollTo(math.max(0, y - step))
            else
                if y >= maxY - 2 then return false end
                scrollTo(math.min(maxY, y + step))
            end
            return true
        end

        local pass = 0
        while token == favToken and pass < MAX_PASS do
            pass += 1
            local changedInPass = 0
            scrollTo(fromBottom and maxScroll() or 0)
            fWait(0.35, token)
            -- kanvas bisa memanjang setelah kartu terbawah dimuat; pastikan benar-benar di dasar
            if fromBottom and isScroll() then
                for _ = 1, 4 do
                    local m = maxScroll()
                    if sc.CanvasPosition.Y >= m - 2 then break end
                    scrollTo(m)
                    fWait(0.25, token)
                end
            end
            if pass == 1 then
                local where
                if not isScroll() then
                    where = "daftar tidak bisa digulir, semua kartu dicek langsung"
                elseif fromBottom then
                    where = string.format("mulai dari bawah (gulir %d/%d)", math.floor(sc.CanvasPosition.Y), math.floor(maxScroll()))
                else
                    where = "mulai dari atas"
                end
                setFishStatus("Ikan: " .. (wantFav and "favorite" or "unfavorite") .. " · " .. where)
            end
            while token == favToken do
                local info = findTarget()
                if info then
                    local okC = X.robustClick("fishFav", function() return info.favBtn end,
                        function() return isFav(info) == wantFav end,
                        function() return token == favToken end, 2.5)
                    if okC then
                        changed += 1
                        changedInPass += 1
                    else
                        failed += 1
                        tries[info.card] = (tries[info.card] or 0) + 1
                    end
                    setFishStatus(string.format("Ikan: %s %d · putaran %d%s",
                        wantFav and "favorite" or "unfavorite", changed, pass,
                        failed > 0 and (" · gagal " .. failed) or ""))
                    fWait(0.15, token)
                else
                    if not stepScroll() then break end
                    fWait(0.35, token)
                end
            end
            if changedInPass == 0 then break end
        end
        if token ~= favToken then return false, "dihentikan" end
        return true, string.format("%s %d ikan dalam %d putaran%s",
            wantFav and "Difavoritkan" or "Favorit dilepas", changed, pass,
            failed > 0 and (", gagal " .. failed) or "")
    end

    local function runFav(wantFav)
        if favRunning then
            favToken += 1
            favRunning = false
            setFishStatus("Ikan: dihentikan")
            toast("Favorite ikan dihentikan", T.muted)
            return
        end
        favRunning = true
        favToken += 1
        local token = favToken
        task.spawn(function()
            local okRun, ok, msg = pcall(setFavAll, wantFav, token)
            if not okRun then ok, msg = false, tostring(ok) end
            if token == favToken then
                favRunning = false
                setFishStatus("Ikan: " .. tostring(msg))
                toast(tostring(msg), ok and T.ok or T.warn)
            end
        end)
    end

    -- tombol ★ FAV ALL / ☆ UNFAV ALL menempel di atas bar filter tas (tab Ikan)
    task.spawn(function()
        local old = player:WaitForChild("PlayerGui"):FindFirstChild("NadiHubFishBar")
        if old then old:Destroy() end
        local bar = Instance.new("ScreenGui")
        bar.Name = "NadiHubFishBar"
        bar.ResetOnSpawn = false
        bar.DisplayOrder = 60
        bar.Enabled = false
        bar.Parent = player:WaitForChild("PlayerGui")
        local holder = make("Frame", bar, {
            Size = UDim2.fromOffset(196, 26), BackgroundTransparency = 1
        })
        make("UIListLayout", holder, {
            FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6),
            SortOrder = Enum.SortOrder.LayoutOrder
        })
        local function mk(text, order, bg)
            local b = make("TextButton", holder, {
                Size = UDim2.fromOffset(95, 26), LayoutOrder = order, BackgroundColor3 = bg,
                Text = text, TextColor3 = T.dark, Font = Enum.Font.GothamBold, TextSize = 11,
                AutoButtonColor = true
            })
            corner(b, 6)
            return b
        end
        local favB = mk("★ FAV ALL", 1, T.warn)
        local unfB = mk("☆ UNFAV ALL", 2, T.panel2)
        unfB.TextColor3 = T.text
        favB.MouseButton1Click:Connect(function() runFav(true) end)
        unfB.MouseButton1Click:Connect(function() runFav(false) end)

        while gui.Parent do
            local show = false
            if X.fishCfg.showBar ~= false and fishTabOpen() then
                local mf, g = invFrame()
                local cf = mf and mf:FindFirstChild("ContentFrame")
                local fb = cf and cf:FindFirstChild("FilterBar")
                if fb and fb:IsA("GuiObject") then
                    show = true
                    if g and g:IsA("ScreenGui") then bar.IgnoreGuiInset = g.IgnoreGuiInset end
                    local p, sz = fb.AbsolutePosition, fb.AbsoluteSize
                    holder.Position = UDim2.fromOffset(p.X + sz.X - 196, p.Y - 30)
                end
            end
            bar.Enabled = show
            favB.Text = favRunning and "■ STOP" or "★ FAV ALL"
            unfB.Text = favRunning and "■ STOP" or "☆ UNFAV ALL"
            task.wait(0.2)
        end
        bar:Destroy()
    end)

    addFeature({
        id = "fishFavAll", name = "Favorite All (ikan terfilter)", page = "fish", kind = "action", rowOrder = 208,
        key = nil,
        run = function() runFav(true) end
    })
    addFeature({
        id = "fishUnfavAll", name = "Unfavorite All (ikan terfilter)", page = "fish", kind = "action", rowOrder = 209,
        key = nil,
        run = function() runFav(false) end
    })
    addFeature({
        id = "fishFilterView", name = "Saring Tampilan Tas Sesuai Filter", page = "fish", kind = "toggle", rowOrder = 206,
        key = nil,
        get = function() return X.fishCfg.filterView end,
        run = function()
            X.fishCfg.filterView = not X.fishCfg.filterView
            scheduleSave()
        end
    })
    addFeature({
        id = "fishFavTop", name = "Ikan Favorit Dipisah di Atas", page = "fish", kind = "toggle", rowOrder = 207,
        key = nil,
        get = function() return X.fishCfg.favTop end,
        run = function()
            X.fishCfg.favTop = not X.fishCfg.favTop
            scheduleSave()
        end
    })
    addFeature({
        id = "fishCount", name = "Hitung Ikan Terfilter", page = "fish", kind = "action", rowOrder = 210,
        key = nil,
        run = function()
            task.spawn(function()
                favToken += 1
                local token = favToken
                if not openFishTab(token) then toast("Tab Ikan tidak bisa dibuka", T.warn) return end
                fWait(0.4, token)
                local m, f = 0, 0
                for _, card in ipairs(cards()) do
                    if shown(card) or card:GetAttribute("ArchHidden") then
                        local info = readCard(card)
                        if info and matches(info) then
                            m += 1
                            if info.fav then f += 1 end
                        end
                    end
                end
                local msg = string.format("Terlihat di tas: %d ikan cocok filter, %d sudah favorit", m, f)
                setFishStatus("Ikan: " .. msg)
                toast(msg, T.accent)
            end)
        end
    })
end)()


---------------------------------------------------------------------
-- SEMBUNYIKAN KARAKTER SENDIRI (hanya di layar sendiri)
-- Meniru opsi game "Sembunyikan pemain lain", tapi untuk karakter kita.
-- CATATAN PENTING: ini efek sisi client. Posisi & karakter kita tetap
-- dikirim server ke pemain lain, jadi pemain lain TETAP melihat kita.
-- Yang bisa ikut hilang untuk orang lain cuma label nama di atas kepala
-- (opsi terpisah), karena pengaturan Humanoid itu memang direplikasi.
---------------------------------------------------------------------
;(function()
    local hideOn = false
    local hideTagOn = false
    local renderConn = nil
    local charConn = nil
    local tagState = nil   -- {dist = ..., type = ...} nilai asli sebelum disembunyikan

    local function setHidden(ch, on)
        if not ch then return end
        for _, d in ipairs(ch:GetDescendants()) do
            if d:IsA("BasePart") then
                d.LocalTransparencyModifier = on and 1 or 0
            elseif d:IsA("Decal") or d:IsA("Texture") then
                d.LocalTransparencyModifier = on and 1 or 0
            elseif d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") then
                if on then
                    if d:GetAttribute("ArchHubWasOn") == nil then d:SetAttribute("ArchHubWasOn", d.Enabled) end
                    d.Enabled = false
                elseif d:GetAttribute("ArchHubWasOn") ~= nil then
                    d.Enabled = d:GetAttribute("ArchHubWasOn") == true
                    d:SetAttribute("ArchHubWasOn", nil)
                end
            end
        end
    end

    local function stopHide()
        if renderConn then renderConn:Disconnect() renderConn = nil end
        if charConn then charConn:Disconnect() charConn = nil end
        setHidden(player.Character, false)
    end

    local function startHide()
        stopHide()
        -- LocalTransparencyModifier di-reset tiap frame oleh kamera, jadi dipasang ulang terus
        renderConn = RunService.RenderStepped:Connect(function()
            if not hideOn or not gui.Parent then return end
            setHidden(player.Character, true)
        end)
        table.insert(connections, renderConn)
        charConn = player.CharacterAdded:Connect(function(ch)
            if not hideOn then return end
            task.wait(0.5)
            setHidden(ch, true)
        end)
        table.insert(connections, charConn)
        setHidden(player.Character, true)
    end

    -- label nama/health di atas kepala milik kita sendiri
    local function setTag(on)
        local ch = player.Character
        local hum = ch and ch:FindFirstChildOfClass("Humanoid")
        if not hum then return false end
        if on then
            tagState = tagState or {dist = hum.NameDisplayDistance, type = hum.DisplayDistanceType}
            pcall(function()
                hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
                hum.NameDisplayDistance = 0
                hum.HealthDisplayDistance = 0
            end)
        elseif tagState then
            pcall(function()
                hum.DisplayDistanceType = tagState.type
                hum.NameDisplayDistance = tagState.dist
            end)
            tagState = nil
        end
        return true
    end

    addFeature({
        id = "hideSelf", name = "Sembunyikan Karakter Sendiri", page = "settings", kind = "toggle", rowOrder = 70,
        key = nil,
        get = function() return hideOn end,
        run = function()
            hideOn = not hideOn
            if hideOn then
                startHide()
                toast("Karakter disembunyikan di layarmu (pemain lain tetap melihatmu)", T.ok)
            else
                stopHide()
                toast("Karakter ditampilkan lagi", T.muted)
            end
        end
    })

    addFeature({
        id = "hideSelfTag", name = "Sembunyikan Nama Sendiri", page = "settings", kind = "toggle", rowOrder = 71,
        key = nil,
        get = function() return hideTagOn end,
        run = function()
            hideTagOn = not hideTagOn
            if not setTag(hideTagOn) then
                hideTagOn = not hideTagOn
                toast("Karakter belum siap", T.warn)
                return
            end
            toast(hideTagOn and "Label nama disembunyikan" or "Label nama ditampilkan lagi", hideTagOn and T.ok or T.muted)
        end
    })

    table.insert(connections, player.CharacterAdded:Connect(function()
        task.wait(1)
        if hideTagOn then setTag(true) end
    end))
end)()

---------------------------------------------------------------------
-- MODE RINGAN / FPS BOOST
-- Menurunkan beban render: kualitas grafis minimum, bayangan & air mati,
-- semua efek partikel/asap/api dimatikan, plus batas FPS (butuh executor
-- yang punya setfpscap). Semua perubahan disimpan nilai aslinya dan
-- dikembalikan saat mode dimatikan. Tidak mengirim apa pun ke server.
---------------------------------------------------------------------
;(function()
    local Lighting = game:GetService("Lighting")
    local perfOn = false
    local saved = nil
    local fxConn = nil

    local function setPerfStatus(text)
        if X.perfStatusLbl then X.perfStatusLbl.Text = text end
    end

    local function isFx(d)
        return d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam")
            or d:IsA("Smoke") or d:IsA("Fire") or d:IsA("Sparkles")
    end

    local function offFx(d)
        if d.Enabled ~= false then
            d:SetAttribute("ArchFxOn", true)
            d.Enabled = false
        end
    end

    -- jalan bertahap supaya tidak bikin lag sesaat di map besar
    local function sweepFx(on)
        local n = 0
        local okAll = pcall(function()
            for i, d in ipairs(workspace:GetDescendants()) do
                if isFx(d) then
                    if on then
                        offFx(d)
                        n += 1
                    elseif d:GetAttribute("ArchFxOn") ~= nil then
                        d.Enabled = true
                        d:SetAttribute("ArchFxOn", nil)
                        n += 1
                    end
                end
                if i % 2000 == 0 then task.wait() end
            end
        end)
        return okAll and n or 0
    end

    local function capFps(v)
        local setCap = (type(setfpscap) == "function" and setfpscap)
            or (type(set_fps_cap) == "function" and set_fps_cap) or nil
        if not setCap then return false end
        return (pcall(setCap, v))
    end

    local function applyPerf(on)
        if on then
            if not saved then
                saved = {}
                pcall(function() saved.shadow = Lighting.GlobalShadows end)
                pcall(function()
                    saved.decor = workspace.Terrain.Decoration
                    saved.wave = workspace.Terrain.WaterWaveSize
                    saved.waveSpd = workspace.Terrain.WaterWaveSpeed
                    saved.refl = workspace.Terrain.WaterReflectance
                end)
                pcall(function() saved.quality = settings().Rendering.QualityLevel end)
                if type(getfpscap) == "function" then pcall(function() saved.cap = getfpscap() end) end
            end
            pcall(function() Lighting.GlobalShadows = false end)
            pcall(function()
                workspace.Terrain.Decoration = false
                workspace.Terrain.WaterWaveSize = 0
                workspace.Terrain.WaterWaveSpeed = 0
                workspace.Terrain.WaterReflectance = 0
            end)
            pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
            pcall(function()
                local ugs = UserSettings():GetService("UserGameSettings")
                ugs.SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1
            end)
            local n = sweepFx(true)
            -- efek baru yang muncul kemudian ikut dimatikan
            if not fxConn then
                fxConn = workspace.DescendantAdded:Connect(function(d)
                    if perfOn and isFx(d) then
                        task.defer(function() if perfOn then pcall(offFx, d) end end)
                    end
                end)
                table.insert(connections, fxConn)
            end
            local capped = X.perfCfg.fpsCap > 0 and capFps(X.perfCfg.fpsCap)
            setPerfStatus(string.format("Mode Ringan: ON · %d efek dimatikan · FPS %s", n,
                capped and ("dibatasi " .. X.perfCfg.fpsCap) or "tidak dibatasi (executor tidak mendukung)"))
        else
            if fxConn then fxConn:Disconnect() fxConn = nil end
            local n = sweepFx(false)
            if saved then
                pcall(function() Lighting.GlobalShadows = saved.shadow end)
                pcall(function()
                    workspace.Terrain.Decoration = saved.decor
                    workspace.Terrain.WaterWaveSize = saved.wave
                    workspace.Terrain.WaterWaveSpeed = saved.waveSpd
                    workspace.Terrain.WaterReflectance = saved.refl
                end)
                pcall(function() settings().Rendering.QualityLevel = saved.quality end)
                pcall(function()
                    local ugs = UserSettings():GetService("UserGameSettings")
                    ugs.SavedQualityLevel = Enum.SavedQualitySetting.Automatic
                end)
                if saved.cap and saved.cap > 0 then capFps(saved.cap) else capFps(240) end
                saved = nil
            end
            setPerfStatus(string.format("Mode Ringan: OFF · %d efek dinyalakan lagi", n))
        end
    end

    addFeature({
        id = "perfLite", name = "Mode Ringan (FPS Boost)", page = "settings", kind = "toggle", rowOrder = 73,
        key = nil,
        get = function() return perfOn end,
        run = function()
            perfOn = not perfOn
            X.perfCfg.on = perfOn
            task.spawn(function() applyPerf(perfOn) end)
            toast(perfOn and "Mode Ringan: ON" or "Mode Ringan: OFF", perfOn and T.ok or T.muted)
            scheduleSave()
        end
    })

    addFeature({
        id = "perfSweep", name = "Matikan Efek yang Baru Muncul (1x)", page = "settings", kind = "action", rowOrder = 75,
        key = nil,
        run = function()
            task.spawn(function()
                local n = sweepFx(true)
                toast(n .. " efek dimatikan", T.ok)
                setPerfStatus("Mode Ringan: " .. (perfOn and "ON" or "OFF") .. " · " .. n .. " efek dimatikan manual")
            end)
        end
    })

    X.perfApplyCap = function()
        if perfOn and X.perfCfg.fpsCap > 0 then return capFps(X.perfCfg.fpsCap) end
        return false
    end

    task.defer(function()
        task.wait(3)
        if X.perfCfg.on and not perfOn then
            perfOn = true
            applyPerf(true)
            updateAllRows()
        end
    end)
end)()

---------------------------------------------------------------------
-- AUTO MANCING CEPAT (Fast Fishing)
-- Memangkas jeda sisi client di FishingSystem game (jeda lempar, jeda
-- gigitan, jarak tap minigame, jeda kirim tangkapan), lalu mengeklem
-- hasilnya supaya permintaan tangkapan tidak pernah mendahului jendela
-- server. Lantai server dibaca dari CatchResult argumen ke-6 (detik per
-- tangkapan): 5 tanpa gamepass speed, 3.3333 dengan gamepass.
-- Loop AUTO tetap milik game; script tidak mengirim RemoteEvent sendiri.
---------------------------------------------------------------------
;(function()
    local RS = game:GetService("ReplicatedStorage")

    local MIN_WAIT = 0.03    -- jeda terpendek yang boleh dikembalikan
    local PACED_MIN = 0.8    -- jeda >= ini dianggap jeda gigitan berpacing

    local ffOn = false
    local ffToken = 0
    local ffHookReady = false
    local ffHookNote = "belum dicek"

    -- Telemetry selalu hidup (hanya membaca CatchResult) supaya lantai
    -- server sudah diketahui sebelum fitur dinyalakan.
    local tele = {
        interval = nil,   -- CatchResult arg6 apa adanya
        lastCatch = nil,  -- os.clock() tangkapan terakhir
        lastPaced = nil,  -- os.clock() saat jeda berpacing selesai
        tail = 1.0,       -- perkiraan waktu jeda-selesai -> tangkapan mendarat
        catches = 0, rejects = 0, clean = 0,
        sum = 0, n = 0, last = nil, best = nil
    }

    local function setFfStatus(text, color)
        if X.ffStatusLbl then
            X.ffStatusLbl.Text = text
            X.ffStatusLbl.TextColor3 = color or T.ok
        end
    end

    local function fishingFolder()
        return RS:FindFirstChild("FishingSystem")
    end

    ---------------------------------------------------------------
    -- TOMBOL AUTO MILIK GAME (FishingGui.AutoButton, label anak "Text")
    ---------------------------------------------------------------
    local function autoButton()
        local fg = playerGui:FindFirstChild("FishingGui")
        local btn = fg and fg:FindFirstChild("AutoButton")
        if btn and btn:IsA("TextButton") then return btn end
        return nil
    end

    local function autoButtonOn(btn)
        btn = btn or autoButton()
        if not btn then return nil end
        local lbl = btn:FindFirstChild("Text")
        local t = string.upper(((lbl and lbl.Text) or btn.Text) or "")
        if string.find(t, "OFF", 1, true) then return false end
        if string.find(t, "ON", 1, true) then return true end
        return nil
    end

    local function ensureGameAuto()
        local btn = autoButton()
        if not btn then return false, "tombol AUTO game belum ada (pegang rod dulu)" end
        if autoButtonOn(btn) == true then return true, "AUTO game sudah ON" end
        if type(X.fireSignal) ~= "function" then return false, "getconnections tidak ada, nyalakan AUTO manual" end

        local fired = X.fireSignal(btn, "MouseButton1Click")
        if not fired then fired = X.fireSignal(btn, "Activated") end
        if not fired then return false, "tombol AUTO tidak merespons, nyalakan manual" end

        local t = 0
        while t < 1.5 do
            task.wait(0.1)
            t += 0.1
            if autoButtonOn(btn) == true then return true, "AUTO game dinyalakan" end
        end
        return autoButtonOn(btn) == true, "status AUTO game tidak berubah"
    end

    ---------------------------------------------------------------
    -- PAKSA MODE CEPAT: atribut dibaca client saat dipakai, jadi menulis
    -- lokal sudah membalik semua cabang cepat. Tulisan tidak replikasi.
    -- Hanya menulis atribut yang memang belum bernilai benar, supaya akun
    -- yang asli punya gamepass tidak kehilangan nilainya saat fitur OFF.
    ---------------------------------------------------------------
    local wrote = {has = false, dis = false}

    local function applySpoof()
        local ok = true
        if player:GetAttribute("HasFishingSpeed") ~= true then
            ok = pcall(function() player:SetAttribute("HasFishingSpeed", true) end) and ok
            wrote.has = true
        end
        if player:GetAttribute("DisableFishingSpeed") == true then
            ok = pcall(function() player:SetAttribute("DisableFishingSpeed", false) end) and ok
            wrote.dis = true
        end
        return ok
    end

    local function restoreSpoof()
        if wrote.has then
            pcall(function() player:SetAttribute("HasFishingSpeed", nil) end)
            wrote.has = false
        end
        if wrote.dis then
            pcall(function() player:SetAttribute("DisableFishingSpeed", nil) end)
            wrote.dis = false
        end
    end

    ---------------------------------------------------------------
    -- HITUNGAN PACING
    ---------------------------------------------------------------
    local function effInterval()
        local srv = tele.interval
        if type(srv) ~= "number" or srv ~= srv or srv <= 0 then return nil end
        local manual = X.ffCfg.minInterval
        if type(manual) == "number" and manual > srv then return manual end
        return srv
    end

    -- Jeda terpendek yang masih membuat tangkapan mendarat pada atau
    -- sesudah lastCatch + interval + margin.
    local function pacedFloor()
        local iv = effInterval()
        if not iv or not tele.lastCatch then return nil end
        local remain = tele.lastCatch + iv + X.ffCfg.margin - os.clock() - tele.tail
        if remain < 0 then remain = 0 end
        return remain
    end

    ---------------------------------------------------------------
    -- DAFTAR SCRIPT YANG BOLEH DISENTUH SCALER
    ---------------------------------------------------------------
    local ffScripts = {}
    local ffScriptsAt = 0

    local function buildFfScripts()
        local list = {}
        local ps = player:FindFirstChild("PlayerScripts")
        local s = ps and ps:FindFirstChild("FishingSystem")
        if s then list[s] = true end

        local root = fishingFolder()
        local mods = root and root:FindFirstChild("FishingModules")
        if mods then
            for _, c in ipairs(mods:GetChildren()) do
                if c:IsA("ModuleScript") then list[c] = true end
            end
        end

        ffScripts = list
        ffScriptsAt = os.clock()

        local n = 0
        for _ in pairs(list) do n += 1 end
        return n
    end

    local getCaller = (type(getcallingscript) == "function" and getcallingscript) or nil

    local function callerIsFishing()
        if not getCaller then return false end
        local ok, src = pcall(getCaller)
        if not ok or not src then return false end
        if ffScripts[src] then return true end
        -- PlayerScripts.FishingSystem baru ada sesudah join; segarkan daftar
        -- paling sering sekali per detik.
        if os.clock() - ffScriptsAt > 1 then
            buildFfScripts()
            return ffScripts[src] == true
        end
        return false
    end

    ---------------------------------------------------------------
    -- SCALER task.wait / task.delay (butuh hookfunction + getcallingscript)
    ---------------------------------------------------------------
    local realWait, realDelay
    local ffScalerOk = false   -- false => ffWait/ffDelay jadi passthrough

    local function scaleShort(d)
        local v = d * X.ffCfg.scale
        if v < MIN_WAIT then v = MIN_WAIT end
        if v > d then v = d end
        return v
    end

    local function ffWait(d)
        if not realWait then
            -- jendela teoretis sebelum closure asli tersimpan; tiru durasinya
            -- lewat Heartbeat supaya tidak pernah jadi jeda nol.
            local t = 0
            local target = (type(d) == "number" and d == d and d > 0) and d or 0
            while t < target do
                t += RunService.Heartbeat:Wait()
            end
            return t
        end
        if not (ffOn and ffScalerOk) or type(d) ~= "number" or d ~= d or d <= 0 then
            return realWait(d)
        end
        if not callerIsFishing() then
            return realWait(d)
        end

        if d >= PACED_MIN then
            local floorV = pacedFloor()
            if not floorV then
                -- lantai server belum diketahui: jalankan penuh daripada menebak
                local e = realWait(d)
                tele.lastPaced = os.clock()
                return e
            end
            local v = scaleShort(d)
            if v < floorV then v = floorV end
            if v > d then v = d end
            local e = realWait(v)
            tele.lastPaced = os.clock()
            return e
        end

        return realWait(scaleShort(d))
    end

    local function ffDelay(d, fn, ...)
        if not realDelay then
            return task.defer(fn, ...)
        end
        if not (ffOn and ffScalerOk) or type(d) ~= "number" or d ~= d or d <= 0 then
            return realDelay(d, fn, ...)
        end
        -- jeda panjang di script ini adalah watchdog 12 detik dan retry
        -- kiriman server; biarkan apa adanya.
        if d > 0.6 or not callerIsFishing() then
            return realDelay(d, fn, ...)
        end
        return realDelay(scaleShort(d), fn, ...)
    end

    local function installHook()
        if ffHookReady then return true end

        local hook = (type(hookfunction) == "function" and hookfunction)
            or (type(replaceclosure) == "function" and replaceclosure) or nil

        if not getCaller then
            ffHookNote = "getcallingscript tidak ada - hanya mode paksa cepat"
            return false
        end
        if not hook then
            ffHookNote = "hookfunction tidak ada - hanya mode paksa cepat"
            return false
        end

        buildFfScripts()

        local okW, oW = pcall(hook, task.wait, ffWait)
        if not okW or type(oW) ~= "function" then
            ffHookNote = "hook task.wait gagal - hanya mode paksa cepat"
            return false
        end
        realWait = oW

        local okD, oD = pcall(hook, task.delay, ffDelay)
        if not okD or type(oD) ~= "function" then
            pcall(hook, ffWait, realWait)   -- batalkan hook pertama
            realWait = nil
            ffHookNote = "hook task.delay gagal - hanya mode paksa cepat"
            return false
        end
        realDelay = oD

        -- Uji yield: sebagian executor gagal yield lintas batas C pada
        -- closure hasil hook. Kalau gagal, scaler dimatikan permanen dan
        -- hook hanya meneruskan ke closure asli.
        local testOk, testDone = false, false
        task.spawn(function()
            testOk = pcall(function() realWait(0.05) end)
            testDone = true
        end)
        local waited = 0
        while not testDone and waited < 1 do
            waited += RunService.Heartbeat:Wait()
        end
        if not testOk then
            ffScalerOk = false
            ffHookReady = false
            ffHookNote = "hook tidak bisa yield di executor ini - hanya mode paksa cepat"
            return false
        end

        ffScalerOk = true
        ffHookReady = true
        ffHookNote = "scaler aktif"
        return true
    end

    ---------------------------------------------------------------
    -- TELEMETRY: CatchResult(rarity, nama, id, big, retryAfter, interval)
    -- rarity == nil + retryAfter angka  => server menolak, tangkapan
    -- ditunda dan dikirim ulang sendiri oleh script game.
    ---------------------------------------------------------------
    local function onReject(retryAfter)
        tele.rejects += 1
        tele.clean = 0
        if X.ffCfg.autoTune then
            X.ffCfg.margin = math.clamp(X.ffCfg.margin + 0.15, 0.06, 1.5)
            setFfStatus(string.format(
                "Mancing Cepat: server menolak (tunggu %.1fs) -> margin naik ke %.2fs",
                retryAfter or 0, X.ffCfg.margin), T.warn)
        else
            setFfStatus(string.format(
                "Mancing Cepat: server menolak (tunggu %.1fs) · auto-tune OFF",
                retryAfter or 0), T.warn)
        end
    end

    local function onCatch(pacing)
        local now = os.clock()

        if type(pacing) == "number" and pacing == pacing and pacing > 0 then
            tele.interval = pacing
        end

        if tele.lastCatch then
            local measured = now - tele.lastCatch
            tele.last = measured
            tele.sum += measured
            tele.n += 1
            if not tele.best or measured < tele.best then tele.best = measured end
        end

        if tele.lastPaced then
            local observed = now - tele.lastPaced
            if observed > 0 and observed < 15 then
                tele.tail = math.clamp(tele.tail * 0.75 + observed * 0.25, 0.15, 4)
            end
            tele.lastPaced = nil
        end

        tele.lastCatch = now
        tele.catches += 1
        tele.clean += 1

        if X.ffCfg.autoTune and tele.clean >= 6 then
            tele.clean = 0
            X.ffCfg.margin = math.clamp(X.ffCfg.margin - 0.02, 0.06, 1.5)
        end
    end

    local function attachTelemetry()
        local root = fishingFolder()
        local cr = root and root:FindFirstChild("CatchResult")
        if not cr or not cr:IsA("RemoteEvent") then return false end

        table.insert(connections, cr.OnClientEvent:Connect(function(rarity, _name, _id, _big, retryAfter, pacing)
            if rarity == nil then
                if type(retryAfter) == "number" and retryAfter == retryAfter and retryAfter >= 0 then
                    onReject(retryAfter)
                end
                return
            end
            onCatch(pacing)
        end))
        return true
    end

    task.spawn(function()
        for _ = 1, 30 do
            if attachTelemetry() then return end
            task.wait(1)
        end
    end)

    table.insert(connections, player:GetAttributeChangedSignal("HasFishingSpeed"):Connect(function()
        if ffOn and X.ffCfg.spoof and player:GetAttribute("HasFishingSpeed") ~= true then
            applySpoof()
        end
    end))
    table.insert(connections, player:GetAttributeChangedSignal("DisableFishingSpeed"):Connect(function()
        if ffOn and X.ffCfg.spoof and player:GetAttribute("DisableFishingSpeed") == true then
            applySpoof()
        end
    end))

    ---------------------------------------------------------------
    -- STATUS
    ---------------------------------------------------------------
    local function statusText()
        local iv = effInterval()
        local avg = tele.n > 0 and (tele.sum / tele.n) or nil
        return string.format(
            "Mancing Cepat: %s · %s\nSiklus: terakhir %s · rata-rata %s · terbaik %s · %s ikan/jam\nLantai server %s + margin %.2fs · tangkapan %d · ditolak %d",
            ffOn and "ON" or "OFF",
            ffHookReady and (ffOn and "paksa cepat + scaler" or "scaler siaga") or ffHookNote,
            tele.last and string.format("%.2fs", tele.last) or "-",
            avg and string.format("%.2fs", avg) or "-",
            tele.best and string.format("%.2fs", tele.best) or "-",
            avg and string.format("%.0f", 3600 / avg) or "-",
            iv and string.format("%.3fs", iv) or "belum terbaca",
            X.ffCfg.margin, tele.catches, tele.rejects
        )
    end


    local function ffStatusLoop(token)
        while ffOn and token == ffToken and gui.Parent do
            setFfStatus(statusText(), tele.rejects > 0 and T.warn or T.ok)
            task.wait(1)
        end
    end

    ---------------------------------------------------------------
    -- PROFIL
    ---------------------------------------------------------------
    X.ffApplyProfile = function(name)
        if name == "Maksimal" then
            X.ffCfg.scale, X.ffCfg.margin = 0.0, 0.08
        elseif name == "Seimbang" then
            X.ffCfg.scale, X.ffCfg.margin = 0.35, 0.12
        elseif name == "Aman" then
            X.ffCfg.scale, X.ffCfg.margin = 0.7, 0.45
        else
            return false
        end
        X.ffCfg.profile = name
        return true
    end

    addFeature({
        id = "fastFish", name = "Mancing Cepat", page = "fish", kind = "toggle", rowOrder = 10,
        key = Enum.KeyCode.F, hotkeyUtama = true,
        key = nil,
        get = function() return ffOn end,
        run = function()
            ffOn = not ffOn
            ffToken += 1

            if ffOn then
                if X.ffCfg.spoof then applySpoof() end
                installHook()

                local token = ffToken
                task.spawn(function() ffStatusLoop(token) end)

                if X.ffCfg.autoPressAuto then
                    task.spawn(function()
                        local ok, note = ensureGameAuto()
                        toast("Mancing Cepat: " .. note, ok and T.ok or T.warn)
                    end)
                end

                if ffHookReady then
                    toast("Mancing Cepat: ON", T.ok)
                else
                    toast("Mancing Cepat: ON · " .. ffHookNote, T.warn)
                end
            else
                restoreSpoof()
                setFfStatus(statusText(), T.muted)
                toast("Mancing Cepat: OFF", T.muted)
            end
            updateAllRows()
        end
    })



    addFeature({
        id = "fastFishPressAuto", name = "Nyalakan AUTO Game saat ON", page = "fish", kind = "toggle", rowOrder = 18,
        key = nil,
        get = function() return X.ffCfg.autoPressAuto end,
        run = function()
            X.ffCfg.autoPressAuto = not X.ffCfg.autoPressAuto
            toast(X.ffCfg.autoPressAuto and "Tombol AUTO game ikut dinyalakan" or "Tombol AUTO game dibiarkan manual",
                T.muted)
            scheduleSave()
        end
    })

    addFeature({
        id = "fastFishAuto", name = "Nyalakan AUTO Game Sekarang", page = "fish", kind = "action", rowOrder = 20,
        key = nil,
        run = function()
            task.spawn(function()
                local ok, note = ensureGameAuto()
                toast("AUTO game: " .. note, ok and T.ok or T.warn)
            end)
        end
    })

    addFeature({
        id = "fastFishReset", name = "Reset Statistik Mancing", page = "fish", kind = "action", rowOrder = 22,
        key = nil,
        run = function()
            tele.catches, tele.rejects, tele.clean = 0, 0, 0
            tele.sum, tele.n, tele.last, tele.best = 0, 0, nil, nil
            tele.tail = 1.0
            setFfStatus(statusText(), T.muted)
            toast("Statistik mancing direset", T.muted)
        end
    })
end)()

---------------------------------------------------------------------
-- PENYIMPANAN (writefile / readfile) + EXPORT / IMPORT + MIGRASI
-- Hanya memakai file API executor; tidak mengirim data ke server.
--   map_<PlaceId>.json : waypoint + rekaman (per map)
--   settings.json      : hotkey, pin, animasi, speed, loop, anti AFK, dll (global)
---------------------------------------------------------------------
;(function()
    local FOLDER = "ArchHub"
    local EXPORT_PREFIX = "ARCHHUB1:"
    local unpackValues = table.unpack or unpack

    -- file rekaman versi lama (script sebelum penyimpanan per-map)
    local LEGACY_FOLDER_FILE = FOLDER .. "/recordings_v1.json"
    local LEGACY_FLAT_FILE = "ArchHub_recordings_v1.json"

    local canWrite = type(readfile) == "function" and type(writefile) == "function"
    local clipboardFn = (type(setclipboard) == "function" and setclipboard)
        or (type(toclipboard) == "function" and toclipboard)
        or nil

    Storage.canWrite = canWrite

    -- folder khusus NadiHub (kalau executor mendukung makefolder)
    local useFolder = false
    if canWrite and type(makefolder) == "function" then
        local okF = pcall(function()
            if type(isfolder) ~= "function" or not isfolder(FOLDER) then
                makefolder(FOLDER)
            end
        end)
        useFolder = okF
        if okF and type(isfolder) == "function" then
            local okI, exists = pcall(isfolder, FOLDER)
            useFolder = okI and exists == true
        end
    end

    local pathPrefix = useFolder and (FOLDER .. "/") or "ArchHub_"

    -- data per akun: ArchHub/users/u_<UserId>/ (UserId tetap walau username diganti)
    local userKey = "u_" .. tostring(player.UserId)
    local userPrefix = pathPrefix .. userKey .. "_"
    if useFolder then
        local okU = pcall(function()
            for _, dir in ipairs({FOLDER .. "/users", FOLDER .. "/users/" .. userKey}) do
                if type(isfolder) ~= "function" or not isfolder(dir) then makefolder(dir) end
            end
        end)
        if okU and type(isfolder) == "function" then
            local okI, exists = pcall(isfolder, FOLDER .. "/users/" .. userKey)
            okU = okI and exists == true
        end
        if okU then userPrefix = FOLDER .. "/users/" .. userKey .. "/" end
    end

    local mapFile = userPrefix .. "map_" .. tostring(game.PlaceId) .. ".json"     -- per akun + per map
    local settingsFile = userPrefix .. "settings.json"                             -- per akun
    local importFile = pathPrefix .. "import.txt"
    Storage.userFolder = userPrefix

    local function fileExists(path)
        if type(isfile) == "function" then
            local ok, res = pcall(isfile, path)
            if ok and res == true then return true end
        end
        return (pcall(readfile, path))
    end

    -- akun yang baru pertama kali memakai penyimpanan per akun: salin data lama (global)
    -- sebagai titik awal supaya waypoint/setelan tidak hilang.
    Storage.copiedFromGlobal = false
    if canWrite then
        local pairsToCopy = {
            {pathPrefix .. "map_" .. tostring(game.PlaceId) .. ".json", mapFile},
            {pathPrefix .. "settings.json", settingsFile},
        }
        for _, pr in ipairs(pairsToCopy) do
            if pr[1] ~= pr[2] and not fileExists(pr[2]) and fileExists(pr[1]) then
                local okR, raw = pcall(readfile, pr[1])
                if okR and type(raw) == "string" and raw ~= "" and pcall(writefile, pr[2], raw) then
                    Storage.copiedFromGlobal = true
                end
            end
        end
    end

    -- info file per akun untuk profil (nama terakhir, waktu dipakai)
    Storage.profileFile = userPrefix .. "profile.json"

    local function rnd(n, decimals)
        local m = 10 ^ decimals
        return math.floor(n * m + 0.5) / m
    end

    local function jsonDecode(text)
        local ok, res = pcall(function()
            return HttpService:JSONDecode(text)
        end)
        if ok then return res end
        return nil
    end

    -- CFrame disimpan sebagai posisi + orientasi (6 angka) supaya kecil dan tetap valid
    local function encodeCF(cf)
        local p = cf.Position
        local rx, ry, rz = cf:ToOrientation()
        return {rnd(p.X, 2), rnd(p.Y, 2), rnd(p.Z, 2), rnd(rx, 3), rnd(ry, 3), rnd(rz, 3)}
    end

    local function decodeCF(a)
        return CFrame.new(a[1], a[2], a[3]) * CFrame.fromOrientation(a[4], a[5], a[6])
    end

    local function allNumbers(a, count)
        if type(a) ~= "table" then return false end
        for i = 1, count do
            local v = a[i]
            if type(v) ~= "number" or v ~= v then return false end
        end
        return true
    end

    local function encodeWaypoint(wp)
        return {n = wp.name, c = encodeCF(wp.cframe), f = wp.favorite, d = wp.delay}
    end

    local function decodeWaypoint(obj)
        if type(obj) ~= "table" or not allNumbers(obj.c, 6) then return nil end
        return {
            name = type(obj.n) == "string" and obj.n or "Waypoint",
            cframe = decodeCF(obj.c),
            favorite = obj.f == true,
            delay = math.clamp(tonumber(obj.d) or DEFAULT_DELAY, MIN_DELAY, MAX_DELAY)
        }
    end

    -- frame: {t, x, y, z, rx, ry, rz, moveX, moveZ, jump(0/1), walkSpeed}
    local function encodeFrame(f)
        local p = f.cf.Position
        local rx, ry, rz = f.cf:ToOrientation()
        return {
            rnd(f.t, 3), rnd(p.X, 2), rnd(p.Y, 2), rnd(p.Z, 2),
            rnd(rx, 3), rnd(ry, 3), rnd(rz, 3),
            rnd(f.move.X, 2), rnd(f.move.Z, 2),
            f.jump and 1 or 0, rnd(f.ws, 1)
        }
    end

    local function decodeFrame(a)
        if not allNumbers(a, 11) then return nil end
        return {
            t = a[1],
            cf = CFrame.new(a[2], a[3], a[4]) * CFrame.fromOrientation(a[5], a[6], a[7]),
            move = Vector3.new(a[8], 0, a[9]),
            jump = a[10] == 1,
            ws = a[11]
        }
    end

    local function encodeRecording(rec)
        local frames = {}
        for i, f in ipairs(rec.frames) do
            frames[i] = encodeFrame(f)
        end
        return {n = rec.name, fr = frames}
    end

    local function decodeRecording(obj)
        if type(obj) ~= "table" or type(obj.fr) ~= "table" then return nil end

        local frames = {}
        local lastT = -1
        for _, a in ipairs(obj.fr) do
            local frame = decodeFrame(a)
            if frame and frame.t >= lastT then
                lastT = frame.t
                table.insert(frames, frame)
            end
        end
        if #frames < 2 then return nil end

        return {
            name = type(obj.n) == "string" and obj.n or "Rekaman",
            frames = frames,
            duration = frames[#frames].t
        }
    end

    -- backup file lama satu kali per sesi, sebelum ditimpa
    local backedUp = false
    local function backupOnce()
        if backedUp then return end
        backedUp = true
        pcall(function()
            if fileExists(mapFile) then
                writefile(mapFile .. ".bak", readfile(mapFile))
            end
        end)
    end

    local saveWarned = false

    saveNow = function()
        if not canWrite or X.dead then return false end

        local mapData = {
            version = 1,
            recCounter = recCounter,
            waypoints = {},
            recordings = {}
        }
        for i, wp in ipairs(waypoints) do
            mapData.waypoints[i] = encodeWaypoint(wp)
        end
        for i, rec in ipairs(recordings) do
            mapData.recordings[i] = encodeRecording(rec)
        end

        mapData.auto = {
            grill = autoSpots.grill and encodeCF(autoSpots.grill) or nil,
            cook = autoSpots.cook and encodeCF(autoSpots.cook) or nil,
            fish = autoSpots.fish and encodeCF(autoSpots.fish) or nil,
            toko = autoSpots.toko and encodeCF(autoSpots.toko) or nil,
            event = autoSpots.event and encodeCF(autoSpots.event) or nil,
            eventBack = autoSpots.eventBack and encodeCF(autoSpots.eventBack) or nil
        }

        local settings = {
            version = 1,
            auto = {
                preset = autoCfg.preset,
                autoRestock = autoCfg.autoRestock,
                restockGap = autoCfg.restockGap,
                grillTab = autoCfg.grillTab,
                grillInterval = autoCfg.grillInterval,
                cookTab = autoCfg.cookTab,
                cookRecipe = autoCfg.cookRecipe,
                cookPlus = autoCfg.cookPlus,
                cookWait = autoCfg.cookWait,
                clickMode = autoCfg.clickMode,
                rodBack = autoCfg.rodBack,
                settleDelay = autoCfg.settleDelay,
                bagRefresh = autoCfg.bagRefresh,
                bagSell = autoCfg.bagSell,
                sellMode = autoCfg.sellMode,
                autoBuy = autoCfg.autoBuy,
                buyMinCoins = autoCfg.buyMinCoins,
                buyMode = autoCfg.buyMode,
                buyTimes = autoCfg.buyTimes,
                buyMaxStock = autoCfg.buyMaxStock,
                buyMax = autoCfg.buyMax,
                buySelected = autoCfg.buySelected,
                buyCatalog = autoCfg.buyCatalog
            },
            machine = {
                thr = X.mrCfg.thr,
                thrTimeout = X.mrCfg.thrTimeout,
                missOnFail = X.mrCfg.missOnFail,
                precise = X.mrCfg.precise,
                lagMs = X.mrCfg.lagMs,
                leadMs = X.mrCfg.leadMs,
                fpsBoost = X.mrCfg.fpsBoost
            },
            perf = {
                on = X.perfCfg.on,
                fpsCap = X.perfCfg.fpsCap
            },
            crate = {
                stopOn = X.crateCfg.stopOn,
                maxOpen = X.crateCfg.maxOpen,
                keep = X.crateCfg.keep,
                src = X.crateCfg.src,
                b5Btn = X.crateCfg.b5Btn,
                b5Max = X.crateCfg.b5Max
            },
            fastfish = {
                profile = X.ffCfg.profile,
                scale = X.ffCfg.scale,
                margin = X.ffCfg.margin,
                autoTune = X.ffCfg.autoTune,
                minInterval = X.ffCfg.minInterval,
                spoof = X.ffCfg.spoof,
                autoPressAuto = X.ffCfg.autoPressAuto
            },
            fish = {
                name = X.fishCfg.name, mut = X.fishCfg.mut,
                minW = X.fishCfg.minW, maxW = X.fishCfg.maxW,
                filterView = X.fishCfg.filterView, favTop = X.fishCfg.favTop
            },
            pet = {
                enabled = X.petCfg.enabled,
                autoRod = X.petCfg.autoRod,
                presets = X.petCfg.presets
            },
            luck = {
                enabled = X.luckCfg.enabled,
                threshold = X.luckCfg.threshold,
                linkEvent = X.luckCfg.linkEvent,
                webhook = X.luckCfg.webhook
            },
            event = {
                activeDur = X.eventCfg.activeDur,
                breakDur = X.eventCfg.breakDur,
                anchor = X.eventCfg.anchor,
                maps = (function()
                    local list = {}
                    for id in pairs(X.eventMaps) do table.insert(list, id) end
                    return list
                end)()
            },
            hotkeys = {},
            pinned = {},
            anim = animEnabled,
            skalaUI = skalaManual,   -- nil = ukuran otomatis
            autosave = autosaveEnabled,
            antiAfk = antiAfkEnabled,
            legacyMigrated = legacyMigrated,
            speed = replaySpeed,
            routeLoop = loopEnabled,
            replayLoop = replayLoop,
            nearest = (startMode == "nearest")
        }
        for _, def in ipairs(features) do
            settings.hotkeys[def.id] = def.key and def.key.Name or ""
            if def.pinned then
                settings.pinned[def.id] = true
            end
        end

        backupOnce()

        local ok, err = pcall(function()
            writefile(mapFile, HttpService:JSONEncode(mapData))
            writefile(settingsFile, HttpService:JSONEncode(settings))
        end)

        if not ok then
            if not saveWarned then
                saveWarned = true
                toast("Gagal menyimpan: " .. tostring(err), T.danger)
            end
            return false
        end
        return true
    end

    -- auto-save: ditunda 1 detik supaya banyak perubahan beruntun hanya menulis satu kali
    local saveToken = 0
    scheduleSave = function()
        if not autosaveEnabled or not canWrite or X.dead then return end
        saveToken += 1
        local token = saveToken
        task.delay(1, function()
            if token == saveToken then
                saveNow()
            end
        end)
    end

    -- return: true, jumlahWaypoint, jumlahRekaman | false, alasan
    function Storage.loadMap()
        if not canWrite then return false, "nofs" end
        if not fileExists(mapFile) then return false, "none" end

        local okR, raw = pcall(readfile, mapFile)
        if not okR or type(raw) ~= "string" or raw == "" then return false, "read" end

        local data = jsonDecode(raw)
        if type(data) ~= "table" then return false, "corrupt" end

        local newWaypoints, newRecordings = {}, {}

        if type(data.waypoints) == "table" then
            for _, obj in ipairs(data.waypoints) do
                local wp = decodeWaypoint(obj)
                if wp then table.insert(newWaypoints, wp) end
            end
        end
        if type(data.recordings) == "table" then
            for _, obj in ipairs(data.recordings) do
                local rec = decodeRecording(obj)
                if rec then table.insert(newRecordings, rec) end
            end
        end

        waypoints = newWaypoints
        recordings = newRecordings
        recCounter = math.max(tonumber(data.recCounter) or 0, #newRecordings)
        selected = nil
        recSelected = nil

        autoSpots.grill, autoSpots.cook, autoSpots.fish = nil, nil, nil
        autoSpots.event, autoSpots.eventBack, autoSpots.toko = nil, nil, nil
        if type(data.auto) == "table" then
            if allNumbers(data.auto.grill, 6) then autoSpots.grill = decodeCF(data.auto.grill) end
            if allNumbers(data.auto.cook, 6) then autoSpots.cook = decodeCF(data.auto.cook) end
            if allNumbers(data.auto.fish, 6) then autoSpots.fish = decodeCF(data.auto.fish) end
            if allNumbers(data.auto.toko, 6) then autoSpots.toko = decodeCF(data.auto.toko) end
            if allNumbers(data.auto.event, 6) then autoSpots.event = decodeCF(data.auto.event) end
            if allNumbers(data.auto.eventBack, 6) then autoSpots.eventBack = decodeCF(data.auto.eventBack) end
        end

        return true, #newWaypoints, #newRecordings
    end

    function Storage.loadSettings()
        if not canWrite or not fileExists(settingsFile) then return end

        local okR, raw = pcall(readfile, settingsFile)
        if not okR or type(raw) ~= "string" then return end
        local data = jsonDecode(raw)
        if type(data) ~= "table" then return end

        if type(data.hotkeys) == "table" then
            for _, def in ipairs(features) do
                local v = data.hotkeys[def.id]
                if type(v) == "string" then
                    if v == "" then
                        def.key = nil
                    else
                        local okK, code = pcall(function() return Enum.KeyCode[v] end)
                        if okK and code then
                            def.key = code
                        end
                    end
                end
            end

            -- hindari dua fitur memakai tombol yang sama
            local seen = {}
            for _, def in ipairs(features) do
                if def.key then
                    if seen[def.key] then
                        def.key = nil
                    else
                        seen[def.key] = true
                    end
                end
            end
        end

        if type(data.pinned) == "table" then
            for _, def in ipairs(features) do
                def.pinned = data.pinned[def.id] == true
            end
        end

        if type(data.anim) == "boolean" then animEnabled = data.anim end
        if type(data.skalaUI) == "number" then
            skalaManual = math.clamp(data.skalaUI, 0.7, 1.8)
        else
            skalaManual = nil
        end
        if type(data.autosave) == "boolean" then autosaveEnabled = data.autosave end
        if type(data.antiAfk) == "boolean" then antiAfkEnabled = data.antiAfk end
        if type(data.legacyMigrated) == "boolean" then legacyMigrated = data.legacyMigrated end
        if type(data.routeLoop) == "boolean" then loopEnabled = data.routeLoop end
        if type(data.replayLoop) == "boolean" then replayLoop = data.replayLoop end
        if type(data.nearest) == "boolean" then startMode = data.nearest and "nearest" or "start" end

        if type(data.auto) == "table" then
            local a = data.auto
            local function validTab(v)
                for _, name in ipairs(RARITY_TABS) do
                    if name == v then return true end
                end
                return false
            end
            for _, nm in ipairs(PRESET_NAMES) do
                if a.preset == nm then autoCfg.preset = nm end
            end
            if type(a.autoRestock) == "boolean" then autoCfg.autoRestock = a.autoRestock end
            local rg = tonumber(a.restockGap)
            if rg and rg == rg then autoCfg.restockGap = math.clamp(rg, 30, 3600) end
            if validTab(a.grillTab) then autoCfg.grillTab = a.grillTab end
            if validTab(a.cookTab) then autoCfg.cookTab = a.cookTab end
            if type(a.cookRecipe) == "string" then autoCfg.cookRecipe = string.sub(a.cookRecipe, 1, 40) end
            if a.clickMode == "Virtual" or a.clickMode == "Koneksi" then
                autoCfg.clickMode = a.clickMode
            end
            if type(a.rodBack) == "boolean" then autoCfg.rodBack = a.rodBack end
            local sd = tonumber(a.settleDelay)
            if sd and sd == sd then autoCfg.settleDelay = math.clamp(sd, 0, 10) end
            if type(a.bagRefresh) == "boolean" then autoCfg.bagRefresh = a.bagRefresh end
            if type(a.bagSell) == "boolean" then autoCfg.bagSell = a.bagSell end
            if a.sellMode == "Makanan Saja" or a.sellMode == "Semua + Daging" then autoCfg.sellMode = a.sellMode end
            if type(a.autoBuy) == "boolean" then autoCfg.autoBuy = a.autoBuy end
            local bmc = tonumber(a.buyMinCoins)
            if bmc and bmc == bmc then autoCfg.buyMinCoins = math.max(0, math.floor(bmc)) end
            if a.buyMode == "Borong Semua" or a.buyMode == "Borong Terpilih" or a.buyMode == "Yang Kurang" then autoCfg.buyMode = a.buyMode end
            if type(a.buySelected) == "table" then
                autoCfg.buySelected = {}
                for name, chosen in pairs(a.buySelected) do
                    if type(name) == "string" and chosen == true then autoCfg.buySelected[name] = true end
                end
            end
            if type(a.buyCatalog) == "table" then
                autoCfg.buyCatalog = {}
                for _, name in ipairs(a.buyCatalog) do
                    if type(name) == "string" and name ~= "" then table.insert(autoCfg.buyCatalog, name) end
                end
            end
            local bms = tonumber(a.buyMaxStock)
            if bms and bms == bms then autoCfg.buyMaxStock = math.clamp(math.floor(bms), 0, 1000000) end
            local bt = tonumber(a.buyTimes)
            if bt and bt == bt then autoCfg.buyTimes = math.clamp(math.floor(bt), 1, 50) end
            local bm = tonumber(a.buyMax)
            if bm and bm == bm then autoCfg.buyMax = math.clamp(math.floor(bm), 5, 5000) end
            local gi = tonumber(a.grillInterval)
            if gi and gi == gi then autoCfg.grillInterval = math.clamp(gi, 5, 3600) end
            local cw = tonumber(a.cookWait)
            if cw and cw == cw then autoCfg.cookWait = math.clamp(cw, 3, 1800) end
            local cp = tonumber(a.cookPlus)
            if cp and cp == cp then autoCfg.cookPlus = math.clamp(math.floor(cp), 0, 50) end
        end

        if type(data.machine) == "table" then
            local m = data.machine
            if type(m.precise) == "boolean" then X.mrCfg.precise = m.precise end
            if type(m.missOnFail) == "boolean" then X.mrCfg.missOnFail = m.missOnFail end
            local th = tonumber(m.thr)
            if th and th == th then X.mrCfg.thr = math.clamp(th, 0.9, 0.999) end
            local tt = tonumber(m.thrTimeout)
            if tt and tt == tt then X.mrCfg.thrTimeout = math.clamp(tt, 1, 30) end
            local lg = tonumber(m.lagMs)
            if lg and lg == lg then X.mrCfg.lagMs = math.clamp(lg, 0, 30) end
            local lm = tonumber(m.leadMs)
            if lm and lm == lm then X.mrCfg.leadMs = math.clamp(lm, -100, 200) end
            if type(m.fpsBoost) == "boolean" then X.mrCfg.fpsBoost = m.fpsBoost end
        end

        if type(data.perf) == "table" then
            if type(data.perf.on) == "boolean" then X.perfCfg.on = data.perf.on end
            local fc = tonumber(data.perf.fpsCap)
            if fc and fc == fc then X.perfCfg.fpsCap = math.clamp(math.floor(fc), 0, 360) end
        end

        if type(data.crate) == "table" then
            local mo = tonumber(data.crate.maxOpen)
            if mo and mo == mo then X.crateCfg.maxOpen = math.clamp(math.floor(mo), 0, 100000) end
            local kp = tonumber(data.crate.keep)
            if kp and kp == kp then X.crateCfg.keep = math.clamp(math.floor(kp), 0, 100000) end
            if type(data.crate.stopOn) == "string" then X.crateCfg.stopOn = data.crate.stopOn end
            if data.crate.src == "Crate Bait (tas)" or data.crate.src == "Popup OPEN 1x/5x" then X.crateCfg.src = data.crate.src end
            if data.crate.b5Btn == "OPEN 5x" or data.crate.b5Btn == "OPEN 1x" then X.crateCfg.b5Btn = data.crate.b5Btn end
            local b5m = tonumber(data.crate.b5Max)
            if b5m and b5m == b5m then X.crateCfg.b5Max = math.clamp(math.floor(b5m), 0, 100000) end
        end

        if type(data.fastfish) == "table" then
            local ff = data.fastfish
            if ff.profile == "Seimbang" or ff.profile == "Maksimal"
                or ff.profile == "Aman" or ff.profile == "Kustom" then
                X.ffCfg.profile = ff.profile
            end
            local sc = tonumber(ff.scale)
            if sc and sc == sc then X.ffCfg.scale = math.clamp(sc, 0, 1) end
            local mg = tonumber(ff.margin)
            if mg and mg == mg then X.ffCfg.margin = math.clamp(mg, 0.06, 1.5) end
            local mi = tonumber(ff.minInterval)
            if mi and mi == mi and mi >= 0 then X.ffCfg.minInterval = math.clamp(mi, 0, 60) end
            if type(ff.autoTune) == "boolean" then X.ffCfg.autoTune = ff.autoTune end
            if type(ff.spoof) == "boolean" then X.ffCfg.spoof = ff.spoof end
            if type(ff.autoPressAuto) == "boolean" then X.ffCfg.autoPressAuto = ff.autoPressAuto end
        end

        if type(data.fish) == "table" then
            local fcfg = data.fish
            if type(fcfg.name) == "string" then X.fishCfg.name = fcfg.name end
            if fcfg.mut == "Semua" or fcfg.mut == "Bermutasi" or fcfg.mut == "Tidak Bermutasi" then X.fishCfg.mut = fcfg.mut end
            local a, b = tonumber(fcfg.minW), tonumber(fcfg.maxW)
            if a and a == a and a >= 0 then X.fishCfg.minW = a end
            if b and b == b and b >= 0 then X.fishCfg.maxW = b end
            if type(fcfg.filterView) == "boolean" then X.fishCfg.filterView = fcfg.filterView end
            if type(fcfg.favTop) == "boolean" then X.fishCfg.favTop = fcfg.favTop end
        end

        if type(data.pet) == "table" then
            if type(data.pet.enabled) == "boolean" then X.petCfg.enabled = data.pet.enabled end
            if type(data.pet.autoRod) == "boolean" then X.petCfg.autoRod = data.pet.autoRod end
            if type(data.pet.presets) == "table" then
                for k in pairs(X.petCfg.presets) do
                    if type(data.pet.presets[k]) == "string" then X.petCfg.presets[k] = data.pet.presets[k] end
                end
            end
        end

        if type(data.luck) == "table" then
            local lc = data.luck
            if type(lc.enabled) == "boolean" then X.luckCfg.enabled = lc.enabled end
            local th = tonumber(lc.threshold)
            if th and th == th and th >= 1 then X.luckCfg.threshold = th end
            if type(lc.webhook) == "string" then X.luckCfg.webhook = lc.webhook end
            if type(lc.linkEvent) == "boolean" then X.luckCfg.linkEvent = lc.linkEvent end
        end

        if type(data.event) == "table" then
            local ad = tonumber(data.event.activeDur)
            if ad and ad == ad then X.eventCfg.activeDur = math.clamp(ad, 10, 86400) end
            local bd = tonumber(data.event.breakDur)
            if bd and bd == bd then X.eventCfg.breakDur = math.clamp(bd, 0, 86400) end
            local an = tonumber(data.event.anchor)
            if an and an == an then X.eventCfg.anchor = an end
            if type(data.event.maps) == "table" then
                X.eventMaps = {}
                for _, id in ipairs(data.event.maps) do
                    if type(id) == "string" or type(id) == "number" then
                        X.eventMaps[tostring(id)] = true
                    end
                end
            end
        end

        local sp = tonumber(data.speed)
        if sp and sp == sp then
            replaySpeed = math.clamp(sp, MIN_SPEED, MAX_SPEED)
            speedBox.Text = string.format("%gx", replaySpeed)
        end
    end

    -----------------------------------------------------------------
    -- MIGRASI: rekaman movement dari file versi lama
    -- File lama bersifat global, jadi hanya dimigrasikan sekali (ditandai
    -- legacyMigrated di settings.json). Data Operation lama diabaikan.
    -- File lama tidak dihapus.
    -----------------------------------------------------------------
    local function decodeLegacyRecording(rec)
        if type(rec) ~= "table" or type(rec.frames) ~= "table" then return nil end

        local frames = {}
        local lastT = -1
        for _, f in ipairs(rec.frames) do
            if type(f) == "table" and allNumbers(f.cf, 12) and allNumbers(f.move, 3) then
                local t = tonumber(f.t)
                if t and t == t and t >= lastT then
                    lastT = t
                    table.insert(frames, {
                        t = t,
                        cf = CFrame.new(unpackValues(f.cf, 1, 12)),
                        move = Vector3.new(f.move[1], 0, f.move[3]),
                        jump = f.jump == true,
                        ws = tonumber(f.ws) or 16
                    })
                end
            end
        end
        if #frames < 2 then return nil end

        return {
            name = tostring(rec.name or "Rekaman"),
            frames = frames,
            duration = frames[#frames].t
        }
    end

    local function readLegacyData()
        for _, path in ipairs({LEGACY_FOLDER_FILE, LEGACY_FLAT_FILE}) do
            if fileExists(path) then
                local okR, raw = pcall(readfile, path)
                if okR and type(raw) == "string" and raw ~= "" then
                    local data = jsonDecode(raw)
                    if type(data) == "table" and type(data.recordings) == "table" then
                        return data
                    end
                end
            end
        end
        return nil
    end

    -- return: nil (tidak ada yang dimigrasi) | jumlah rekaman yang dimasukkan
    function Storage.migrateLegacy()
        if not canWrite or legacyMigrated then return nil end

        local data = readLegacyData()
        if not data then return nil end

        local added = 0
        for _, saved in ipairs(data.recordings) do
            local rec = decodeLegacyRecording(saved)
            if rec then
                table.insert(recordings, rec)
                added += 1
            end
        end

        legacyMigrated = true
        recCounter = math.max(recCounter, #recordings)
        if added > 0 and not recSelected then
            recSelected = #recordings
        end
        saveNow() -- simpan hasil migrasi + penanda legacyMigrated sekarang juga
        return added
    end

    function Storage.updateStatus()
        if canWrite then
            storageStatus.Text = "Auto-save: " .. (autosaveEnabled and "ON" or "OFF") .. "\nFile: " .. mapFile
            storageStatus.TextColor3 = T.ok
        else
            storageStatus.Text = "writefile/readfile tidak tersedia di executor ini. Gunakan Export/Import."
            storageStatus.TextColor3 = T.warn
        end
    end

    -- EXPORT: rekaman terpilih -> teks "ARCHHUB1:{...}" (clipboard dan/atau file)
    local function exportSelected()
        local rec = recSelected and recordings[recSelected]
        if not rec then
            toast("Pilih rekaman dulu", T.warn)
            return
        end

        local okE, code = pcall(function()
            return EXPORT_PREFIX .. HttpService:JSONEncode(encodeRecording(rec))
        end)
        if not okE then
            toast("Gagal membuat kode export", T.danger)
            return
        end

        local copied = false
        if clipboardFn then
            copied = pcall(clipboardFn, code)
        end

        local savedPath = nil
        if canWrite then
            local safeName = (string.gsub(rec.name, "[^%w_%-]", "_"))
            local exportPath = pathPrefix .. "export_" .. safeName .. ".txt"
            if pcall(writefile, exportPath, code) then
                savedPath = exportPath
            end
        end

        if copied and savedPath then
            toast("Export: disalin ke clipboard + file " .. savedPath, T.ok)
        elseif copied then
            toast("Export: kode disalin ke clipboard", T.ok)
        elseif savedPath then
            toast("Export: kode disimpan di file " .. savedPath, T.ok)
        else
            toast("Export gagal: clipboard dan writefile tidak tersedia", T.danger)
        end
    end

    -- IMPORT: dari kolom tempel, atau dari file import.txt kalau kolom kosong
    local function importCode()
        local raw = string.match(importBox.Text or "", "^%s*(.-)%s*$") or ""

        if raw == "" then
            if canWrite and fileExists(importFile) then
                local okR, fileText = pcall(readfile, importFile)
                if okR and type(fileText) == "string" then
                    raw = string.match(fileText, "^%s*(.-)%s*$") or ""
                end
            end
            if raw == "" then
                toast("Tempel kode di kolom, atau simpan kode ke " .. importFile, T.warn)
                return
            end
        end

        if string.sub(raw, 1, #EXPORT_PREFIX) ~= EXPORT_PREFIX then
            toast("Kode tidak valid (harus diawali " .. EXPORT_PREFIX .. ")", T.warn)
            return
        end

        local obj = jsonDecode(string.sub(raw, #EXPORT_PREFIX + 1))
        local rec = decodeRecording(obj)
        if not rec then
            toast("Kode rusak atau tidak lengkap", T.danger)
            return
        end

        rec.name = rec.name .. " (import)"
        table.insert(recordings, rec)
        recSelected = #recordings
        importBox.Text = ""

        refreshRec()
        setRecInfo("Diimpor: " .. rec.name .. " (" .. fmtDuration(rec.duration) .. ")")
        toast("Rekaman diimpor: " .. rec.name, T.ok)
        scheduleSave()
    end

    addFeature({
        id = "saveNow", name = "Save Now", page = "rec", kind = "action", rowOrder = 110,
        key = nil,
        run = function()
            if not canWrite then
                toast("writefile/readfile tidak tersedia di executor ini", T.warn)
                return
            end
            if saveNow() then
                toast(string.format("Disimpan: %d waypoint, %d rekaman", #waypoints, #recordings), T.ok)
            else
                toast("Gagal menyimpan (cek izin file executor)", T.danger)
            end
        end
    })

    addFeature({
        id = "loadNow", name = "Load From File", page = "rec", kind = "action", rowOrder = 111,
        key = nil,
        run = function()
            if routeRunning or recording or playing or autoRunning then
                toast("Hentikan rute/rekaman/replay/auto dulu", T.warn)
                return
            end
            local ok, a, b = Storage.loadMap()
            if ok then
                refresh()
                refreshRec()
                setInfo("Selected: none")
                setRecInfo(string.format("Dimuat: %d waypoint, %d rekaman", a, b))
                toast(string.format("Dimuat: %d waypoint, %d rekaman", a, b), T.ok)
            elseif a == "nofs" then
                toast("writefile/readfile tidak tersedia di executor ini", T.warn)
            elseif a == "none" then
                toast("Belum ada file simpan untuk map ini", T.warn)
            else
                toast("File simpan rusak atau tidak terbaca", T.danger)
            end
        end
    })
    -- Tanpa tab Record, tombol simpan/muat dipindah ke Settings.
    featureById["saveNow"].page = "settings"
    featureById["loadNow"].page = "settings"


    addFeature({
        id = "autosave", name = "Auto-Save", page = "settings", kind = "toggle", rowOrder = 12,
        key = nil,
        get = function() return autosaveEnabled end,
        run = function()
            autosaveEnabled = not autosaveEnabled
            Storage.updateStatus()
            if canWrite then
                saveNow() -- simpan status toggle ini supaya tidak hilang
            end
            toast(autosaveEnabled and "Auto-save: ON" or "Auto-save: OFF (gunakan Save Now)", T.muted)
        end
    })
end)()

---------------------------------------------------------------------
-- BARIS FITUR
---------------------------------------------------------------------
-- cari fitur lain yang sudah memakai tombol ini
local function keyOwner(keyCode, exceptDef)
    for _, def in ipairs(features) do
        if def ~= exceptDef and def.key == keyCode then
            return def
        end
    end
    return nil
end

updateAllRows = function()
    if refreshHotkeyRows then refreshHotkeyRows() end
    for i = #rowUpdaters, 1, -1 do
        local r = rowUpdaters[i]
        if not r.frame.Parent then
            table.remove(rowUpdaters, i)
        else
            r.update()
        end
    end
end

-- baris fitur: [nama] [pin] [switch / RUN]; hotkey dikelola terpusat di Settings
local function buildFeatureRow(parent, def, layoutOrder)
    local row = make("Frame", parent, {
        Size = UDim2.new(1, -6, 0, 40),
        LayoutOrder = layoutOrder,
        BackgroundColor3 = T.panel
    })
    corner(row, 8)
    stroke(row, T.line, 1, 0)

    make("TextLabel", row, {
        Size = UDim2.new(1, -92, 1, 0),
        Position = UDim2.fromOffset(14, 0),
        BackgroundTransparency = 1,
        Text = def.name,
        TextColor3 = T.text,
        TextSize = 13,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd
    })

    -- kontrol kanan: switch (toggle) atau tombol RUN (action)
    local switch, knob, runBtn
    if def.kind == "toggle" then
        switch = make("TextButton", row, {
            Size = UDim2.fromOffset(40, 20),
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            BackgroundColor3 = T.off,
            Text = "",
            AutoButtonColor = false
        })
        corner(switch, 10)
        knob = make("Frame", switch, {
            Size = UDim2.fromOffset(16, 16),
            AnchorPoint = Vector2.new(0, 0.5),
            Position = UDim2.new(0, 2, 0.5, 0),
            BackgroundColor3 = T.text,
            BorderSizePixel = 0
        })
        corner(knob, 8)
    else
        runBtn = make("TextButton", row, {
            Size = UDim2.fromOffset(40, 22),
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            BackgroundColor3 = T.accent,
            Text = "RUN",
            TextColor3 = T.dark,
            Font = Enum.Font.GothamBold,
            TextSize = 10
        })
        corner(runBtn, 6)
    end

    local pin = make("TextButton", row, {
        Size = UDim2.fromOffset(24, 24),
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -58, 0.5, 0),
        BackgroundTransparency = 1,
        Text = "☆",
        TextColor3 = T.muted,
        Font = Enum.Font.GothamBold,
        TextSize = 16
    })

    local function update()
        pin.Text = def.pinned and "★" or "☆"
        pin.TextColor3 = def.pinned and T.accent or T.muted

        if switch then
            local on = def.get()
            tw(switch, {BackgroundColor3 = on and T.accent or T.off})
            tw(knob, {Position = on and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0)})
        end
    end

    local function trigger()
        def.run()
        updateAllRows()
    end

    if switch then
        switch.MouseButton1Click:Connect(trigger)
    else
        runBtn.MouseButton1Click:Connect(trigger)
    end

    pin.MouseButton1Click:Connect(function()
        def.pinned = not def.pinned
        toast(def.name .. (def.pinned and " di-pin" or " dilepas dari pin"), T.muted)
        scheduleSave()
        updateAllRows()
        rebuildPinned()
    end)

    table.insert(rowUpdaters, {frame = row, update = update})
    update()
    return row
end

rebuildPinned = function()
    clearPage(pages.pinned)
    sectionTitle(pages.pinned, "PINNED", 0)

    local n = 0
    for _, def in ipairs(features) do
        if def.pinned then
            n += 1
            buildFeatureRow(pages.pinned, def, n)
        end
    end

    if n == 0 then
        noteLabel(pages.pinned, "Belum ada fitur yang di-pin. Klik ikon ☆ pada sebuah fitur untuk menambahkannya ke sini.", 1, T.muted, 40)
    end
end

-- isi baris fitur ke tiap halaman
do
    local holders = {route = pages.route, rec = recRight, settings = pages.settings, auto = pages.auto, crate = pages.crate,
        fish = pages.fish, amethyst = pages.amethyst, notif = pages.notif, pet = pages.pet}
    for _, def in ipairs(features) do
        if holders[def.page] then
            buildFeatureRow(holders[def.page], def, def.rowOrder or def.order)
        end
    end
end

-- PAGE AUTO: status + pengaturan (nilai disimpan lewat sistem penyimpanan)
;(function()
    local page = pages.auto
    local ev            -- halaman yang sedang diisi (dipakai beberapa bagian di bawah)

    local function buildCycleRow(label, order, options, get, set, parent)
        local row = make("Frame", parent or page, {
            Size = UDim2.new(1, -6, 0, 40),
            LayoutOrder = order,
            BackgroundColor3 = T.panel
        })
        corner(row, 8)
        stroke(row, T.line, 1, 0)

        make("TextLabel", row, {
            Size = UDim2.new(1, -140, 1, 0),
            Position = UDim2.fromOffset(14, 0),
            BackgroundTransparency = 1,
            Text = label,
            TextColor3 = T.text,
            TextSize = 13,
            Font = Enum.Font.Gotham,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd
        })

        local btn = make("TextButton", row, {
            Size = UDim2.fromOffset(110, 24),
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            BackgroundColor3 = T.panel2,
            Text = "",
            TextColor3 = T.accent,
            Font = Enum.Font.GothamBold,
            TextSize = 11
        })
        corner(btn, 6)
        stroke(btn, T.line, 1, 0)

        local function update()
            btn.Text = tostring(get())
        end

        btn.MouseButton1Click:Connect(function()
            local current, index = get(), 1
            for i, v in ipairs(options) do
                if v == current then index = i end
            end
            set(options[index % #options + 1])
            scheduleSave()
            updateAllRows()
        end)

        table.insert(rowUpdaters, {frame = row, update = update})
        update()
    end

    local function buildInputRow(label, order, placeholder, get, set, parent)
        local row = make("Frame", parent or page, {
            Size = UDim2.new(1, -6, 0, 40),
            LayoutOrder = order,
            BackgroundColor3 = T.panel
        })
        corner(row, 8)
        stroke(row, T.line, 1, 0)

        make("TextLabel", row, {
            Size = UDim2.new(1, -140, 1, 0),
            Position = UDim2.fromOffset(14, 0),
            BackgroundTransparency = 1,
            Text = label,
            TextColor3 = T.text,
            TextSize = 13,
            Font = Enum.Font.Gotham,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd
        })

        local box = make("TextBox", row, {
            Size = UDim2.fromOffset(110, 24),
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            BackgroundColor3 = T.panel2,
            PlaceholderText = placeholder,
            PlaceholderColor3 = T.muted,
            Text = "",
            TextColor3 = T.text,
            ClearTextOnFocus = false,
            Font = Enum.Font.Code,
            TextSize = 11
        })
        corner(box, 6)
        stroke(box, T.line, 1, 0)

        local function update()
            if not box:IsFocused() then
                box.Text = tostring(get())
            end
        end

        box.FocusLost:Connect(function()
            set(box.Text)
            box.Text = tostring(get())
            scheduleSave()
        end)

        table.insert(rowUpdaters, {frame = row, update = update})
        update()
    end


    local fishPage = pages.fish
    sectionTitle(fishPage, "FAVORITE IKAN", 200)
    X.fishStatusLbl = noteLabel(fishPage, "Ikan: siap", 201, T.ok, 20)
    buildInputRow("Cari Nama/Mutasi (kosong = pakai pencarian tas)", 202, "",
        function() return X.fishCfg.name end,
        function(text) X.fishCfg.name = (text:gsub("^%s+", ""):gsub("%s+$", "")) end, fishPage)
    buildCycleRow("Mutasi", 203, {"Semua", "Bermutasi", "Tidak Bermutasi"},
        function() return X.fishCfg.mut end,
        function(v) X.fishCfg.mut = v end, fishPage)
    local function kgSetter(field)
        return function(text)
            local t = (text:gsub("[%s,]", ""):gsub("kg$", ""))
            if t == "" then X.fishCfg[field] = 0 return end
            local v = tonumber(t)
            if v and v == v and v >= 0 then X.fishCfg[field] = v else toast("Berat tidak valid (contoh: 1000)", T.warn) end
        end
    end
    buildInputRow("Berat Min (kg, 0 = bebas)", 204, "0", function() return X.fishCfg.minW end, kgSetter("minW"), fishPage)
    buildInputRow("Berat Max (kg, 0 = bebas)", 205, "0", function() return X.fishCfg.maxW end, kgSetter("maxW"), fishPage)
    noteLabel(fishPage, "Tas dibuka otomatis ke tab Ikan, lalu bintang tiap kartu ditekan sambil menggulir. Kolom Cari di sini mengalahkan kotak pencarian game. Tekan lagi untuk berhenti.", 211, T.muted, 32)



    ev = pages.notif
    sectionTitle(ev, "NOTIFIKASI LUCK SERVER", 100)
    X.luckStatusLbl = noteLabel(ev, "Luck server: OFF", 101, T.ok, 58)
    buildInputRow("Ambang Luck Server", 103, "10000000",
        function() return string.format("%d", X.luckCfg.threshold) end,
        function(text)
            local v = tonumber((string.gsub(text, "[%.,%s]", "")))
            if v and v == v and v >= 1 then
                X.luckCfg.threshold = v
            else
                toast("Angka tidak valid (contoh: 10000000)", T.warn)
            end
        end, ev)
    buildInputRow("Webhook Discord (opsional)", 104, "https://discord.com/api/webhooks/...",
        function() return X.luckCfg.webhook ~= "" and "(tersimpan)" or "" end,
        function(text)
            text = string.gsub(text, "^%s+", ""):gsub("%s+$", "")
            if text == "(tersimpan)" then return end
            if text == "" or string.find(text, "^https://") then
                X.luckCfg.webhook = text
                toast(text == "" and "Webhook dihapus" or "Webhook disimpan", T.ok)
            else
                toast("URL webhook harus diawali https://", T.warn)
            end
        end, ev)
    noteLabel(ev, "Cek tiap 10 detik. Notifikasi muncul sekali tiap kali luck naik melewati ambang (muncul lagi kalau sempat turun lalu naik). Kalau tulisan 'belum terbaca', buka Pengaturan -> Statistik sekali. Webhook Discord dipakai supaya notif sampai ke HP walau kamu tidak sedang melihat layar; kosongkan kalau tidak perlu.", 106, T.muted, 72)
    noteLabel(ev, "Combo Auto Event: kalau luck server >= ambang, Auto Teleport Event Amethyst dinyalakan otomatis; kalau 2x cek berturut-turut (sekitar 20 detik) luck di bawah ambang, Auto Event dimatikan dan kalau karakter sedang di gua, ia dipulangkan ke Spot Kembali (atau posisi sebelum teleport). Tetap perlu Spot Event di tab Amethyst Falls. Combo ini jalan walau Notifikasi Luck Server dimatikan.", 109, T.muted, 58)

    -- PAGE MANCING: Mancing Cepat (lantai pacing dibaca dari server)
    sectionTitle(pages.settings, "PERFORMA", 72)
    X.perfStatusLbl = noteLabel(pages.settings, "Mode Ringan: OFF", 74, T.ok, 32)
    buildInputRow("Batas FPS (0 = tanpa batas)", 76, "30",
        function() return X.perfCfg.fpsCap end,
        function(text)
            local v = tonumber(text)
            if v and v == v then
                X.perfCfg.fpsCap = math.clamp(math.floor(v), 0, 360)
                if X.perfApplyCap then X.perfApplyCap() end
                scheduleSave()
            else
                toast("Angka tidak valid (0 - 360)", T.warn)
            end
        end, pages.settings)
    noteLabel(pages.settings, "Mode Ringan menurunkan kualitas grafis ke level terendah, mematikan bayangan, ombak & pantulan air, dan mematikan semua efek partikel/asap/api di map, lalu membatasi FPS. Semua nilai aslinya disimpan dan dikembalikan saat dimatikan. Batas FPS butuh executor yang punya setfpscap. Buat hemat CPU paling terasa, pakai juga opsi game sendiri: Pengaturan -> Tampilan -> Sembunyikan pemain lain.", 78, T.muted, 72)

    ev = pages.fish
    sectionTitle(ev, "MANCING CEPAT", 0)
    X.ffStatusLbl = noteLabel(ev, "Mancing Cepat: OFF · lantai server belum terbaca", 1, T.ok, 58)

    buildCycleRow("Profil", 4, {"Seimbang", "Maksimal", "Aman"},
        function() return X.ffCfg.profile end,
        function(v)
            if X.ffApplyProfile and X.ffApplyProfile(v) then
                toast(string.format("Profil %s · skala %.2f · margin %.2fs", v, X.ffCfg.scale, X.ffCfg.margin), T.muted)
            end
        end, ev)
    buildInputRow("Skala Jeda (0 = sependek mungkin)", 5, "0.35",
        function() return string.format("%.2f", X.ffCfg.scale) end,
        function(text)
            local v = tonumber((string.gsub(text, ",", ".")))
            if v and v == v then
                X.ffCfg.scale = math.clamp(v, 0, 1)
                X.ffCfg.profile = "Kustom"
            else
                toast("Angka tidak valid (0 - 1)", T.warn)
            end
        end, ev)
    buildInputRow("Margin Aman (detik)", 6, "0.12",
        function() return string.format("%.2f", X.ffCfg.margin) end,
        function(text)
            local v = tonumber((string.gsub(text, ",", ".")))
            if v and v == v then
                X.ffCfg.margin = math.clamp(v, 0.06, 1.5)
                X.ffCfg.profile = "Kustom"
            else
                toast("Angka tidak valid (0.06 - 1.5)", T.warn)
            end
        end, ev)
    buildInputRow("Interval Minimum (0 = ikut server)", 7, "0",
        function() return string.format("%.2f", X.ffCfg.minInterval) end,
        function(text)
            local v = tonumber((string.gsub(text, ",", ".")))
            if v and v == v and v >= 0 then
                X.ffCfg.minInterval = math.clamp(v, 0, 60)
                toast(v > 0 and string.format("Mancing dibatasi minimal %.2fs per ikan", v)
                    or "Mengikuti lantai server", T.muted)
            else
                toast("Angka tidak valid (0 - 60)", T.warn)
            end
        end, ev)
    noteLabel(ev, "Batas kecepatan ditentukan server, bukan script: tiap tangkapan membawa interval pacing (5 detik tanpa gamepass Fishing Speed, 3,33 detik dengan gamepass). Yang dipangkas di sini hanya jeda sisi client. Kalau permintaan tangkapan mendahului jendela server, game menampilkan 'Menunggu batas waktu mancing' dan mengirim ulang sendiri - ikan tidak hilang, hanya tertunda; Auto-tune Margin akan menaikkan margin sampai tidak terjadi lagi.", 8, T.muted, 86)
    noteLabel(ev, "Cara pakai: pegang rod, nyalakan Mancing Cepat (tombol AUTO game ikut dinyalakan kalau opsinya ON). Siklus pertama jalan panjang kalau belum pernah ada tangkapan di sesi ini - itu normal, lantai server baru terbaca dari tangkapan pertama. Profil Maksimal mengejar lantai server, Aman menyisakan jarak lebih lebar. Akun yang sudah punya gamepass Fishing Speed tidak mendapat tambahan dari Paksa Mode Cepat, hanya dari Skala Jeda.", 9, T.muted, 86)
    noteLabel(ev, "Scaler jeda butuh hookfunction + getcallingscript dari executor. Kalau tidak tersedia, fitur tetap jalan dalam mode paksa cepat saja (atribut) dan statusnya ditulis di baris status.", 10, T.muted, 44)
end)()

---------------------------------------------------------------------
-- PAGE SETTINGS: tombol, hotkey terpusat, catatan
---------------------------------------------------------------------
sectionTitle(pages.settings, "SETTINGS", 0)

-- PROFIL USER: data script tersimpan per akun (UserId)
;(function()
    sectionTitle(pages.settings, "TAMPILAN", 69)

    -- Ukuran tampilan: memperbesar/mengecilkan seluruh isi panel sekaligus.
    do
        local PILIHAN = {
            {nama = "Otomatis",     nilai = nil},
            {nama = "Kecil",        nilai = 0.85},
            {nama = "Normal",       nilai = 1.00},
            {nama = "Besar",        nilai = 1.20},
            {nama = "Sangat Besar", nilai = 1.40},
        }
        local row = make("Frame", pages.settings, {
            Size = UDim2.new(1, -6, 0, 40),
            LayoutOrder = 70,
            BackgroundColor3 = T.panel
        })
        corner(row, 8)
        stroke(row, T.line, 1, 0)
        make("TextLabel", row, {
            Size = UDim2.new(1, -140, 1, 0),
            Position = UDim2.fromOffset(14, 0),
            BackgroundTransparency = 1,
            Text = "Ukuran Tampilan",
            TextColor3 = T.text,
            TextSize = 13,
            Font = Enum.Font.Gotham,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd
        })
        local btn = make("TextButton", row, {
            Size = UDim2.fromOffset(110, 24),
            AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -10, 0.5, 0),
            BackgroundColor3 = T.panel2,
            Text = "Otomatis",
            TextColor3 = T.accent,
            Font = Enum.Font.GothamBold,
            TextSize = 11
        })
        corner(btn, 6)
        stroke(btn, T.line, 1, 0)

        local function indeksSekarang()
            for i, pil in ipairs(PILIHAN) do
                if pil.nilai == skalaManual then return i end
            end
            return 1
        end
        X.refreshSkalaRow = function()
            btn.Text = PILIHAN[indeksSekarang()].nama
        end
        btn.MouseButton1Click:Connect(function()
            local berikut = PILIHAN[indeksSekarang() % #PILIHAN + 1]
            skalaManual = berikut.nilai
            X.refreshSkalaRow()
            if terapkanLayout then pcall(terapkanLayout) end
            scheduleSave()
            toast("Ukuran tampilan: " .. berikut.nama, T.accent)
        end)
        X.refreshSkalaRow()
    end

    noteLabel(pages.settings, "Ukuran Tampilan mengatur besar huruf dan tombol seluruh panel. Otomatis menyesuaikan sendiri dengan layar: di HP panel memakai tab mendatar di atas dan tombol lebih tinggi, di tablet sidebar menyempit, di PC tampilannya penuh. Tata letak dihitung ulang sendiri kalau layar diputar.", 71, T.muted, 60)
    noteLabel(pages.settings, "Sembunyikan Karakter Sendiri hanya berlaku di layarmu, sama seperti opsi 'Sembunyikan pemain lain' milik game: karaktermu tetap dikirim server, jadi pemain lain tetap melihatmu. Tidak ada cara dari sisi script untuk benar-benar menghilang dari layar pemain lain. Yang ikut hilang untuk orang lain cuma label nama di atas kepala, karena pengaturan itu memang direplikasi game.", 72, T.muted, 72)

    sectionTitle(pages.settings, "PROFIL USER", 80)
    local card = make("Frame", pages.settings, {
        Size = UDim2.new(1, -6, 0, 76),
        LayoutOrder = 81,
        BackgroundColor3 = T.panel2,
    })
    corner(card, 8)
    stroke(card, T.accent, 1, 0.6)
    local avatar = make("ImageLabel", card, {
        Size = UDim2.new(0, 60, 0, 60),
        Position = UDim2.new(0, 8, 0, 8),
        BackgroundColor3 = T.panel,
        Image = "",
    })
    corner(avatar, 30)
    local nameLbl = make("TextLabel", card, {
        Size = UDim2.new(1, -80, 0, 20),
        Position = UDim2.new(0, 76, 0, 8),
        BackgroundTransparency = 1,
        Text = player.DisplayName,
        TextColor3 = T.text,
        TextSize = 15,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    })
    local infoLbl = make("TextLabel", card, {
        Size = UDim2.new(1, -80, 0, 44),
        Position = UDim2.new(0, 76, 0, 28),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = T.muted,
        TextSize = 11,
        Font = Enum.Font.Code,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
    })

    local prof = {}
    if Storage.canWrite and Storage.profileFile then
        local okR, raw = pcall(readfile, Storage.profileFile)
        if okR and type(raw) == "string" and raw ~= "" then
            local okJ, d = pcall(function() return HttpService:JSONDecode(raw) end)
            if okJ and type(d) == "table" then prof = d end
        end
    end
    local now = os.time()
    local firstUse = tonumber(prof.firstUse) or now
    local uses = (tonumber(prof.uses) or 0) + 1
    local oldName = type(prof.name) == "string" and prof.name ~= player.Name and prof.name or nil
    if Storage.canWrite and Storage.profileFile then
        pcall(writefile, Storage.profileFile, HttpService:JSONEncode({
            userId = player.UserId, name = player.Name, displayName = player.DisplayName,
            firstUse = firstUse, lastUse = now, uses = uses,
        }))
    end

    infoLbl.Text = string.format("@%s · ID %d\nUmur akun %d hari · dipakai %dx sejak %s%s",
        tostring(player.Name), tonumber(player.UserId) or 0, tonumber(player.AccountAge) or 0, uses, os.date("%d/%m/%Y", firstUse),
        oldName and ("\nNama lama: @" .. oldName) or "")

    noteLabel(pages.settings,
        Storage.canWrite and ("Waypoint, rekaman, dan semua setelan tersimpan khusus akun ini di:\n"
            .. tostring(Storage.userFolder) .. (Storage.copiedFromGlobal and "\n(data lama sudah disalin ke akun ini)" or ""))
        or "writefile/readfile tidak tersedia: setelan tidak bisa disimpan per akun.",
        82, T.muted, 44)

    task.spawn(function()
        local okT, img = pcall(function()
            return Players:GetUserThumbnailAsync(player.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
        end)
        if okT and type(img) == "string" then avatar.Image = img end
    end)
end)()

-- INFO MAP
do
    sectionTitle(pages.settings, "MAP SAAT INI", 90)
    local mapLbl = noteLabel(pages.settings, "", 91, T.text, 44)
    local function updateMapLbl()
        mapLbl.Text = string.format("%s\nPlaceId %d · GameId %d · data disimpan di map_%d.json (per akun)",
            X.mapName(), X.mapInfo.placeId, X.mapInfo.gameId, X.mapInfo.placeId)
    end
    updateMapLbl()
    table.insert(X.mapInfo.onNameChanged, updateMapLbl)
end

do
    local resetBtn = styledButton(pages.settings, "RESET HOTKEYS", T.panel2, T.accent, 34, 100)
    stroke(resetBtn, T.accent, 1, 0.4)
    resetBtn.Size = UDim2.new(1, -6, 0, 34)
    resetBtn.MouseButton1Click:Connect(function()
        for _, def in ipairs(features) do
            def.key = def.defaultKey
        end
        listening = nil
        toast("Semua hotkey dikembalikan ke default", T.ok)
        scheduleSave()
        updateAllRows()
    end)

    sectionTitle(pages.settings, "DAFTAR TOMBOL", 102)

    -- Dari 60-an fitur, hanya yang ditandai hotkeyUtama (alur Cook & Grill,
    -- Mancing, Summit, dan kontrol panel) yang tampil. Sisanya tetap ada,
    -- cuma disembunyikan di balik saklar di bawah ini, dan fitur yang sudah
    -- terlanjur diberi tombol sendiri selalu ikut tampil.
    local hotkeyShowAll = false
    local hotkeyRowFrames = {}
    local refreshHotkeyVisibility

    local showAllRow = make("Frame", pages.settings, {
        Size = UDim2.new(1, -6, 0, 34), LayoutOrder = 103,
        BackgroundColor3 = T.panel
    })
    corner(showAllRow, 7)
    stroke(showAllRow, T.line, 1, 0)
    make("TextLabel", showAllRow, {
        Size = UDim2.new(1, -70, 1, 0), Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1, Text = "Tampilkan Semua Fitur",
        TextColor3 = T.text, TextSize = 11, Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd
    })
    local showAllSwitch = make("TextButton", showAllRow, {
        Size = UDim2.fromOffset(40, 20), AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -10, 0.5, 0), BackgroundColor3 = T.off,
        Text = "", AutoButtonColor = false
    })
    corner(showAllSwitch, 10)
    local showAllKnob = make("Frame", showAllSwitch, {
        Size = UDim2.fromOffset(16, 16), AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 2, 0.5, 0), BackgroundColor3 = T.text,
        BorderSizePixel = 0
    })
    corner(showAllKnob, 8)
    showAllSwitch.MouseButton1Click:Connect(function()
        hotkeyShowAll = not hotkeyShowAll
        refreshHotkeyVisibility()
    end)

    local hotkeyNote = noteLabel(pages.settings,
        "", 104, T.muted, 28)

    local hotkeyRows = {}
    refreshHotkeyRows = function()
        for _, updater in ipairs(hotkeyRows) do updater() end
    end

    refreshHotkeyVisibility = function()
        local tampil = 0
        for _, r in ipairs(hotkeyRowFrames) do
            local lihat = hotkeyShowAll or r.def.hotkeyUtama == true or r.def.key ~= nil
            r.frame.Visible = lihat
            if lihat then tampil += 1 end
        end
        showAllSwitch.BackgroundColor3 = hotkeyShowAll and T.accent or T.off
        showAllKnob.Position = hotkeyShowAll and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0)
        hotkeyNote.Text = hotkeyShowAll
            and string.format("Menampilkan semua %d fitur.", tampil)
            or string.format("Menampilkan %d fitur yang sering dipakai di map ini. Nyalakan saklar di atas kalau mau memberi tombol ke fitur lain.", tampil)
    end

    for i, def in ipairs(features) do
        local row = make("Frame", pages.settings, {
            Size = UDim2.new(1, -6, 0, 34), LayoutOrder = 110 + i,
            BackgroundColor3 = T.panel
        })
        table.insert(hotkeyRowFrames, {frame = row, def = def})
        corner(row, 7)
        stroke(row, T.line, 1, 0)
        make("TextLabel", row, {
            Size = UDim2.new(1, -94, 1, 0), Position = UDim2.fromOffset(10, 0),
            BackgroundTransparency = 1, Text = def.name, TextColor3 = T.text,
            TextSize = 11, Font = Enum.Font.Gotham, TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd
        })
        local keyButton = make("TextButton", row, {
            Size = UDim2.fromOffset(72, 24), AnchorPoint = Vector2.new(1, 0.5),
            Position = UDim2.new(1, -6, 0.5, 0), BackgroundColor3 = T.panel2,
            Text = "—", TextColor3 = T.text, Font = Enum.Font.Code,
            TextSize = 10, AutoButtonColor = true
        })
        corner(keyButton, 6)
        stroke(keyButton, T.line, 1, 0)
        local function updateKey()
            if listening and listening.def == def then
                keyButton.Text = "PRESS KEY"
                keyButton.TextColor3 = T.accent
            else
                keyButton.Text = def.key and def.key.Name or "—"
                keyButton.TextColor3 = def.key and T.text or T.muted
            end
        end
        keyButton.MouseButton1Click:Connect(function()
            local focused = UIS:GetFocusedTextBox()
            if focused then focused:ReleaseFocus() end
            listening = {def = def}
            toast("Tekan tombol untuk " .. def.name .. " · Esc batal · Backspace kosong", T.accent)
            refreshHotkeyRows()
        end)
        table.insert(hotkeyRows, updateKey)
        updateKey()
    end

    refreshHotkeyVisibility()
end

---------------------------------------------------------------------
-- PAGE BERANDA
-- Tab pertama: siapa kamu, paketmu, lalu ringkasan kerja di map ini
-- (Cook & Grill, Mancing, Summit) lengkap dengan saklarnya.
---------------------------------------------------------------------
;(function()
    local page = pages.home

    local function kartu(order, tinggi)
        local f = make("Frame", page, {
            Size = UDim2.new(1, -6, 0, tinggi),
            AutomaticSize = Enum.AutomaticSize.Y,
            LayoutOrder = order,
            BackgroundColor3 = T.panel
        })
        corner(f, 8)
        stroke(f, T.line, 1, 0)
        return f
    end

    ------------------------------------------------------------ kartu profil
    local kProfil = kartu(1, 78)
    local avatar = make("ImageLabel", kProfil, {
        Size = UDim2.fromOffset(56, 56),
        Position = UDim2.fromOffset(10, 11),
        BackgroundColor3 = T.panel2,
        BorderSizePixel = 0,
        Image = ""
    })
    corner(avatar, 28)
    stroke(avatar, T.accent, 1, 0.5)
    make("TextLabel", kProfil, {
        Size = UDim2.new(1, -82, 0, 20),
        Position = UDim2.fromOffset(76, 10),
        BackgroundTransparency = 1,
        Text = player.DisplayName,
        TextColor3 = T.text,
        TextSize = 15,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd
    })
    local lblProfil = make("TextLabel", kProfil, {
        Size = UDim2.new(1, -82, 0, 44),
        Position = UDim2.fromOffset(76, 30),
        BackgroundTransparency = 1,
        Text = string.format("@%s · ID %d", tostring(player.Name), tonumber(player.UserId) or 0),
        TextColor3 = T.muted,
        TextSize = 11,
        Font = Enum.Font.Code,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top
    })
    task.spawn(function()
        local okT, img = pcall(function()
            return Players:GetUserThumbnailAsync(player.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
        end)
        if okT and type(img) == "string" then avatar.Image = img end
    end)

    ------------------------------------------------------------- kartu paket
    local kPaket = kartu(2, 52)
    make("TextLabel", kPaket, {
        Size = UDim2.new(1, -20, 0, 18),
        Position = UDim2.fromOffset(12, 8),
        BackgroundTransparency = 1,
        Text = "Paket " .. tostring(INFO_PAKET.nama),
        TextColor3 = T.accent,
        TextSize = 13,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left
    })
    local lblPaket = make("TextLabel", kPaket, {
        Size = UDim2.new(1, -20, 0, 22),
        Position = UDim2.fromOffset(12, 26),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = T.muted,
        TextSize = 11,
        Font = Enum.Font.Code,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top
    })
    do
        local teks
        if INFO_PAKET.sampai then
            -- sisa hari dihitung kasar dari tanggal UTC, cukup untuk pengingat
            local th, bl, tg = string.match(INFO_PAKET.sampai, "(%d+)-(%d+)-(%d+)")
            local sisa
            if th then
                local akhir = os.time({year = tonumber(th), month = tonumber(bl), day = tonumber(tg),
                    hour = 12, min = 0, sec = 0})
                sisa = math.floor((akhir - os.time()) / 86400)
            end
            teks = "Akses sampai " .. INFO_PAKET.sampai
            if sisa then
                teks = teks .. string.format(" · sisa %d hari", math.max(0, sisa))
                if sisa <= 3 then
                    lblPaket.TextColor3 = T.warn
                end
            end
        elseif INFO_PAKET.nama == "Lengkap" then
            teks = "Akses aktif tanpa batas tanggal"
        else
            teks = "Paket Sederhana: fitur dasar tanpa gate pelanggan"
        end
        lblPaket.Text = teks
    end

    --------------------------------------------------- kartu lokasi & angka
    local kLokasi = kartu(3, 86)
    make("TextLabel", kLokasi, {
        Size = UDim2.new(1, -20, 0, 18),
        Position = UDim2.fromOffset(12, 8),
        BackgroundTransparency = 1,
        Text = "DI MAP INI",
        TextColor3 = T.accent,
        TextSize = 12,
        Font = Enum.Font.Code,
        TextXAlignment = Enum.TextXAlignment.Left
    })
    local lblLokasi = make("TextLabel", kLokasi, {
        Size = UDim2.new(1, -20, 0, 56),
        Position = UDim2.fromOffset(12, 26),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = T.text,
        TextSize = 11,
        Font = Enum.Font.Code,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top
    })

    -- pusat kasar tiap area, dipakai untuk menebak kamu sedang di mana
    local AREA = {
        {nama = "Summit", pusat = Vector3.new(-6938, 2238, 22447)},
        {nama = "Pulau Natal", pusat = Vector3.new(-8800, 2233, 23250)},
    }
    local function namaArea(pos)
        local terdekat, jarak = nil, math.huge
        for _, a in ipairs(AREA) do
            local d = (Vector3.new(pos.X, 0, pos.Z) - Vector3.new(a.pusat.X, 0, a.pusat.Z)).Magnitude
            if d < jarak then terdekat, jarak = a.nama, d end
        end
        if terdekat and jarak < 1200 then
            return terdekat
        end
        return "Area lain"
    end

    local function bacaCoins()
        local v = player:GetAttribute("Coins")
        if type(v) == "number" then return v end
        local ls = player:FindFirstChild("leaderstats")
        local c = ls and ls:FindFirstChild("Coins")
        if c and type(c.Value) == "number" then return c.Value end
        return nil
    end

    local function ringkas(n)
        if not n then return "—" end
        local a = math.abs(n)
        if a >= 1e9 then return string.format("%.2fB", n / 1e9) end
        if a >= 1e6 then return string.format("%.2fM", n / 1e6) end
        if a >= 1e3 then return string.format("%.1fK", n / 1e3) end
        return tostring(math.floor(n))
    end

    local mulaiSesi = os.clock()
    local function perbaruiLokasi()
        local root = getRoot()
        local lokasi = "karakter belum siap"
        if root then
            local p = root.Position
            lokasi = string.format("%s (%d, %d, %d)", namaArea(p),
                math.floor(p.X), math.floor(p.Y), math.floor(p.Z))
        end
        local detik = math.floor(os.clock() - mulaiSesi)
        lblLokasi.Text = string.format(
            "Map   : %s\nPosisi: %s\nCoins : %s   Luck: %s\nSesi  : %02d:%02d:%02d · %d waypoint",
            X.mapName(), lokasi, ringkas(bacaCoins()),
            X.luckTerakhir and ("x" .. ringkas(X.luckTerakhir)) or "—",
            math.floor(detik / 3600), math.floor(detik / 60) % 60, detik % 60,
            #waypoints)
    end
    perbaruiLokasi()

    ------------------------------------------------------ kartu status kerja
    sectionTitle(page, "AKSES CEPAT", 10)
    noteLabel(page, "Saklar yang sama dengan di tab masing-masing, dikumpulkan di sini supaya tidak perlu pindah tab.", 11, T.muted, 26)

    -- urutan sesuai alur yang paling sering dipakai di map ini
    local CEPAT = {"autoGrill", "autoCook", "fillStockNow", "bagSellNow",
        "fastFish", "machineAuto", "savePos", "teleportSel"}
    local adaCepat = 0
    for i, id in ipairs(CEPAT) do
        local def = featureById[id]
        if def then
            adaCepat += 1
            buildFeatureRow(page, def, 20 + i)
        end
    end
    if adaCepat == 0 then
        noteLabel(page, "Belum ada fitur yang bisa ditampilkan di sini.", 21, T.muted, 24)
    end

    -- angka di kartu lokasi diperbarui tiap detik, hanya saat tab ini terbuka
    task.spawn(function()
        while gui.Parent do
            if page.Visible then
                pcall(perbaruiLokasi)
            end
            task.wait(1)
        end
    end)
end)()

---------------------------------------------------------------------
-- SETTINGS DILIPAT PER BAGIAN
-- Isi tab Settings dikelompokkan ulang berdasarkan LayoutOrder yang sudah
-- dipakai di atas, lalu tiap kelompok dibungkus frame yang bisa ditutup.
-- UIListLayout melewati anak yang Visible = false, jadi bagian yang tertutup
-- tidak menyisakan ruang kosong.
---------------------------------------------------------------------
do
    local BAGIAN = {
        {nama = "UMUM",                 dari = 1,   sampai = 68,  buka = true},
        {nama = "TAMPILAN & PERFORMA",  dari = 69,  sampai = 79,  buka = true},
        {nama = "AKUN & DATA",          dari = 80,  sampai = 99,  buka = false},
        {nama = "HOTKEY",               dari = 100, sampai = 998, buka = false},
    }

    -- kumpulkan dulu seluruh anak, baru dipindahkan, supaya frame pembungkus
    -- yang baru dibuat tidak ikut terjaring
    local isiBagian = {}
    for i, b in ipairs(BAGIAN) do
        isiBagian[i] = {}
        for _, anak in ipairs(pages.settings:GetChildren()) do
            if anak:IsA("GuiObject") and anak.LayoutOrder >= b.dari and anak.LayoutOrder <= b.sampai then
                table.insert(isiBagian[i], anak)
            end
        end
    end

    for i, b in ipairs(BAGIAN) do
        local urut = 10 + i * 10

        local kepala = make("TextButton", pages.settings, {
            Size = UDim2.new(1, -6, 0, 30),
            LayoutOrder = urut,
            BackgroundColor3 = T.panel2,
            Text = "",
            AutoButtonColor = false
        })
        corner(kepala, 7)
        stroke(kepala, T.line, 1, 0)

        local panah = make("TextLabel", kepala, {
            Size = UDim2.fromOffset(20, 30),
            Position = UDim2.fromOffset(10, 0),
            BackgroundTransparency = 1,
            Text = "▾",
            TextColor3 = T.accent,
            TextSize = 12,
            Font = Enum.Font.GothamBold
        })
        make("TextLabel", kepala, {
            Size = UDim2.new(1, -40, 1, 0),
            Position = UDim2.fromOffset(32, 0),
            BackgroundTransparency = 1,
            Text = b.nama,
            TextColor3 = T.text,
            TextSize = 12,
            Font = Enum.Font.GothamBold,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd
        })

        local isi = make("Frame", pages.settings, {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            LayoutOrder = urut + 1,
            BackgroundTransparency = 1
        })
        make("UIListLayout", isi, {
            Padding = UDim.new(0, 6),
            SortOrder = Enum.SortOrder.LayoutOrder
        })

        for _, anak in ipairs(isiBagian[i]) do
            anak.Parent = isi
        end

        local buka = b.buka
        local function terapkan()
            isi.Visible = buka
            panah.Text = buka and "▾" or "▸"
        end
        kepala.MouseButton1Click:Connect(function()
            buka = not buka
            terapkan()
        end)
        terapkan()
    end
end

noteLabel(pages.settings, "Semua data tersimpan per akun (UserId). Waypoint dan rekaman per map; hotkey, pin, dan pengaturan per akun di file executor (jika readfile/writefile tersedia). Semua hotkey diatur dari sini.", 999, T.muted, 56)

---------------------------------------------------------------------
-- TAB SIDEBAR + PENCARIAN FITUR
---------------------------------------------------------------------
local tabs = {}
local currentTab = "home"

local function makeTab(id, text, order)
    local btn = make("TextButton", sidebar, {
        Size = UDim2.new(1, -6, 0, 32),
        LayoutOrder = order,
        BackgroundColor3 = T.panel,
        Text = "",
        AutoButtonColor = false
    })
    corner(btn, 8)

    local grad = make("UIGradient", btn, {
        Color = ColorSequence.new(T.accentDeep, T.accent),
        Rotation = 0,
        Enabled = false
    })

    local bar = make("Frame", btn, {
        Size = UDim2.new(0, 3, 0.6, 0),
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 4, 0.5, 0),
        BackgroundColor3 = Color3.fromHex("#3A1F10"),
        BorderSizePixel = 0,
        Visible = false
    })
    corner(bar, 2)

    local label = make("TextLabel", btn, {
        Size = UDim2.new(1, -24, 1, 0),
        Position = UDim2.fromOffset(18, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = T.muted,
        TextSize = 13,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left
    })

    tabs[id] = {btn = btn, grad = grad, bar = bar, label = label, text = text}

    btn.MouseButton1Click:Connect(function()
        currentTab = id
        if searchBox.Text ~= "" then
            searchBox.Text = ""          -- memicu pencarian -> kembali ke tab ini
        else
            showTab(id)
        end
    end)
end

local function setTabActive(tab, active)
    tab.grad.Enabled = active
    tab.btn.BackgroundColor3 = active and Color3.new(1, 1, 1) or T.panel
    tab.bar.Visible = active
    tab.label.TextColor3 = active and T.dark or T.muted
end

makeTab("home", "Beranda", 0)
makeTab("wp", "Waypoint", 1)
makeTab("fish", "Mancing", 6)
makeTab("notif", "Notifikasi", 10)
makeTab("pinned", "Pinned", 11)
makeTab("settings", "Settings", 12)

showTab = function(name)
    for id, page in pairs(pages) do
        page.Visible = (id == name)
    end
    for id, tab in pairs(tabs) do
        setTabActive(tab, id == name)
    end
    if name == "pinned" then
        rebuildPinned()
    end
end

local function runSearch()
    local q = string.lower(searchBox.Text)
    if q == "" then
        showTab(currentTab)
        return
    end

    clearPage(pages.search)
    sectionTitle(pages.search, "RESULTS", 0)

    local n = 0
    for _, def in ipairs(features) do
        if string.find(string.lower(def.name), q, 1, true) then
            n += 1
            buildFeatureRow(pages.search, def, n)
        end
    end
    if n == 0 then
        noteLabel(pages.search, "Tidak ada fitur yang cocok.", 1, T.muted, 24)
    end

    for id, page in pairs(pages) do
        page.Visible = (id == "search")
    end
end

searchBox:GetPropertyChangedSignal("Text"):Connect(runSearch)

---------------------------------------------------------------------
-- TERAPKAN LAYOUT RESPONSIF
-- Dipanggil sekali saat panel dibuat, lalu tiap kali ukuran layar berubah
-- (HP diputar, jendela PC diubah ukurannya, slider skala digeser).
---------------------------------------------------------------------
local TextService = game:GetService("TextService")

local function lebarTeksTab(teks)
    local ok, ukuran = pcall(function()
        return TextService:GetTextSize(teks, 13, Enum.Font.GothamBold, Vector2.new(1000, 100))
    end)
    local w = (ok and ukuran and ukuran.X) or (#teks * 7)
    return math.floor(w + 24)
end

terapkanLayout = function()
    hitungLayout()

    mainScale.Scale = L.skala
    NORMAL_W, NORMAL_H = L.normalW, L.normalH
    MAX_W, MAX_H = L.maxW, L.maxH
    NORMAL_SIZE = UDim2.fromOffset(NORMAL_W, NORMAL_H)
    MAX_SIZE = UDim2.fromOffset(MAX_W, MAX_H)
    HEADER_H = L.headerH

    local sempit = (L.mode == "sempit")

    ------------------------------------------------ ukuran & posisi jendela
    if mode ~= "min" then
        main.Size = (mode == "max") and MAX_SIZE or NORMAL_SIZE
    end
    do
        local v = viewportSize()
        local w = ((mode == "max") and MAX_W or NORMAL_W) * L.skala
        local h = ((mode == "max") and MAX_H or NORMAL_H) * L.skala
        local x, y = main.Position.X.Offset, main.Position.Y.Offset
        if sempit or main.Position.X.Scale ~= 0 or main.Position.Y.Scale ~= 0 then
            -- di HP panel selalu ditengahkan; di PC posisi hasil drag dipertahankan
            x = math.floor((v.X - w) / 2)
            y = math.floor((v.Y - h) / 2)
        end
        main.Position = UDim2.fromOffset(
            math.clamp(x, 0, math.max(0, v.X - w)),
            math.clamp(y, 0, math.max(0, v.Y - h))
        )
    end

    ------------------------------------------------------------------ header
    header.Size = UDim2.new(1, 0, 0, HEADER_H)
    headerLine.Position = UDim2.fromOffset(12, HEADER_H - 1)
    body.Size = UDim2.new(1, 0, 1, -HEADER_H)
    body.Position = UDim2.fromOffset(0, HEADER_H)

    if sempit then
        brandLbl.Size = UDim2.fromOffset(84, 22)
        brandLbl.Position = UDim2.fromOffset(10, 3)
        brandLbl.TextSize = 16
        X.headerMapLbl.Visible = false
        for i, b in ipairs({closeBtn, maxBtn, minBtn}) do
            b.Size = UDim2.fromOffset(26, 26)
            b.Position = UDim2.new(1, -(10 + (i - 1) * 30), 0.5, 0)
        end
        searchBox.Size = UDim2.new(1, -194, 0, 26)
        searchBox.Position = UDim2.new(1, -100, 0.5, 0)
        searchBox.PlaceholderText = "Cari fitur..."
    else
        brandLbl.Size = UDim2.fromOffset(160, 24)
        brandLbl.Position = UDim2.fromOffset(16, 4)
        brandLbl.TextSize = 22
        X.headerMapLbl.Visible = true
        for i, b in ipairs({closeBtn, maxBtn, minBtn}) do
            b.Size = UDim2.fromOffset(28, 26)
            b.Position = UDim2.new(1, -(12 + (i - 1) * 34), 0.5, 0)
        end
        searchBox.Size = UDim2.fromOffset(180, 28)
        searchBox.Position = UDim2.new(1, -118, 0.5, 0)
        searchBox.PlaceholderText = "Cari fitur..."
    end

    ------------------------------------------------------ sidebar / baris tab
    if sempit then
        sidebarLayout.FillDirection = Enum.FillDirection.Horizontal
        sidebar.ScrollingDirection = Enum.ScrollingDirection.X
        sidebar.AutomaticCanvasSize = Enum.AutomaticSize.X
        sidebar.ScrollBarThickness = 0
        sidebar.Size = UDim2.new(1, -20, 0, L.tabStripH)
        sidebar.Position = UDim2.fromOffset(10, 4)
        sidebarDivider.Visible = false

        local atas = 4 + L.tabStripH + 6
        pageHost.Position = UDim2.fromOffset(10, atas)
        pageHost.Size = UDim2.new(1, -20, 1, -atas - 26)
    else
        sidebarLayout.FillDirection = Enum.FillDirection.Vertical
        sidebar.ScrollingDirection = Enum.ScrollingDirection.Y
        sidebar.AutomaticCanvasSize = Enum.AutomaticSize.Y
        sidebar.ScrollBarThickness = 2
        sidebar.Size = UDim2.new(0, L.sidebarW, 1, -38)
        sidebar.Position = UDim2.fromOffset(12, 8)
        sidebarDivider.Visible = true
        sidebarDivider.Position = UDim2.fromOffset(12 + L.sidebarW + 4, 8)

        local kiri = 12 + L.sidebarW + 12
        pageHost.Position = UDim2.fromOffset(kiri, 8)
        pageHost.Size = UDim2.new(1, -kiri - 12, 1, -38)
    end

    for _, tab in pairs(tabs) do
        if sempit then
            tab.btn.Size = UDim2.fromOffset(lebarTeksTab(tab.text), L.tabH)
            tab.label.Size = UDim2.new(1, -12, 1, 0)
            tab.label.Position = UDim2.fromOffset(6, 0)
            tab.label.TextXAlignment = Enum.TextXAlignment.Center
            tab.label.TextSize = 12
            tab.bar.AnchorPoint = Vector2.new(0.5, 1)
            tab.bar.Position = UDim2.new(0.5, 0, 1, -3)
            tab.bar.Size = UDim2.new(1, -16, 0, 3)
        else
            tab.btn.Size = UDim2.new(1, -6, 0, L.tabH)
            tab.label.Size = UDim2.new(1, -24, 1, 0)
            tab.label.Position = UDim2.fromOffset(18, 0)
            tab.label.TextXAlignment = Enum.TextXAlignment.Left
            tab.label.TextSize = (L.sidebarW < 120) and 12 or 13
            tab.bar.AnchorPoint = Vector2.new(0, 0.5)
            tab.bar.Position = UDim2.new(0, 4, 0.5, 0)
            tab.bar.Size = UDim2.new(0, 3, 0.6, 0)
        end
    end

    ------------------------------------------------------------------ footer
    if footerBrand then
        footerBrand.Visible = not sempit
    end
    footerLabel.Size = sempit and UDim2.new(1, -24, 1, 0) or UDim2.new(1, -150, 1, 0)

    ------------------------------------------------------- halaman Waypoint
    -- dua kolom ditumpuk atas-bawah hanya kalau area isinya sempit dan tinggi
    local tumpuk = L.halamanSempit
    if tumpuk then
        filterBox.Size = UDim2.new(1, 0, 0, 30)
        list.Size = UDim2.new(1, 0, 1, -174)
        wpRight.AnchorPoint = Vector2.new(0, 1)
        wpRight.Position = UDim2.new(0, 0, 1, 0)
        wpRight.Size = UDim2.new(1, 0, 0, 132)
        wpRight.ScrollBarThickness = 3
    else
        filterBox.Size = UDim2.new(1, -206, 0, 30)
        list.Size = UDim2.new(1, -206, 1, -36)
        wpRight.AnchorPoint = Vector2.new(1, 0)
        wpRight.Position = UDim2.new(1, 0, 0, 0)
        wpRight.Size = UDim2.new(0, 196, 1, 0)
        wpRight.ScrollBarThickness = 0
    end

    -- halaman Record
    if tumpuk then
        recLeft.Size = UDim2.new(1, 0, 0, 150)
        recLeft.Position = UDim2.fromOffset(0, 0)
        recRight.Position = UDim2.fromOffset(0, 158)
        recRight.Size = UDim2.new(1, 0, 1, -158)
    else
        recLeft.Size = UDim2.new(0, 210, 1, 0)
        recLeft.Position = UDim2.fromOffset(0, 0)
        recRight.Position = UDim2.fromOffset(220, 0)
        recRight.Size = UDim2.new(1, -220, 1, 0)
    end

    ------------------------------------------------- ikon mini tetap di layar
    do
        if X.miniScale then X.miniScale.Scale = L.skala end
        local v = viewportSize()
        local inset = game:GetService("GuiService"):GetGuiInset()
        local w, h = miniIcon.AbsoluteSize.X, miniIcon.AbsoluteSize.Y
        if w > 0 then
            miniIcon.Position = UDim2.fromOffset(
                math.clamp(miniIcon.Position.X.Offset, -inset.X, math.max(-inset.X, v.X - w - inset.X)),
                math.clamp(miniIcon.Position.Y.Offset, -inset.Y, math.max(-inset.Y, v.Y - h - inset.Y))
            )
        end
    end
end

terapkanLayout()

-- Hitung ulang saat layar berubah: HP diputar, jendela diubah, fullscreen.
do
    local jadwal = false
    local function jadwalkan()
        if jadwal then return end
        jadwal = true
        task.delay(0.1, function()
            jadwal = false
            pcall(terapkanLayout)
        end)
    end
    local cam = workspace.CurrentCamera
    if cam then
        table.insert(connections, cam:GetPropertyChangedSignal("ViewportSize"):Connect(jadwalkan))
    end
    table.insert(connections, workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
        local c = workspace.CurrentCamera
        if c then
            table.insert(connections, c:GetPropertyChangedSignal("ViewportSize"):Connect(jadwalkan))
        end
        jadwalkan()
    end))
end

---------------------------------------------------------------------
-- INPUT: HOTKEY
---------------------------------------------------------------------
local function handleListen(input)
    if not listening then return false end
    if input.UserInputType ~= Enum.UserInputType.Keyboard then return false end
    if UIS:GetFocusedTextBox() then return false end

    local def = listening.def
    listening = nil

    local code = input.KeyCode
    if code == Enum.KeyCode.Escape then
        toast("Perubahan hotkey dibatalkan", T.muted)
    elseif code == Enum.KeyCode.Backspace then
        def.key = nil
        toast(def.name .. ": hotkey dikosongkan", T.muted)
        scheduleSave()
    elseif code == Enum.KeyCode.Unknown then
        toast("Tombol tidak dikenali", T.warn)
    else
        local other = keyOwner(code, def)
        if other then
            toast("Tombol " .. code.Name .. " sudah dipakai: " .. other.name, T.warn)
        else
            def.key = code
            toast(def.name .. " → " .. code.Name, T.ok)
            scheduleSave()
        end
    end

    updateAllRows()
    return true
end

table.insert(connections, UIS.InputBegan:Connect(function(input, gameProcessed)
    if handleListen(input) then return end
    if gameProcessed then return end                 -- abaikan kalau input sudah dipakai game/chat
    if UIS:GetFocusedTextBox() then return end       -- abaikan saat sedang mengetik
    if input.UserInputType ~= Enum.UserInputType.Keyboard then return end

    for _, def in ipairs(features) do
        if def.key and def.key == input.KeyCode then
            def.run()
            updateAllRows()
            break
        end
    end
end))

---------------------------------------------------------------------
-- DRAG WINDOW (hanya lewat header)
---------------------------------------------------------------------
do
    local dragging, dragStart, startPos

    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = main.Position
        end
    end)

    table.insert(connections, UIS.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            -- dibatasi tepi layar supaya panel tidak bisa hilang terseret keluar
            local v = viewportSize()
            local w, h = main.AbsoluteSize.X, main.AbsoluteSize.Y
            main.Position = UDim2.fromOffset(
                math.clamp(startPos.X.Offset + delta.X, 0, math.max(0, v.X - w)),
                math.clamp(startPos.Y.Offset + delta.Y, 0, math.max(0, v.Y - h))
            )
        end
    end))

    table.insert(connections, UIS.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
end

---------------------------------------------------------------------
-- INIT
---------------------------------------------------------------------
Storage.loadSettings()
-- pilihan Ukuran Tampilan baru diketahui sesudah setelan dimuat
if terapkanLayout then pcall(terapkanLayout) end
if X.refreshSkalaRow then pcall(X.refreshSkalaRow) end
if X.refreshBuyCards then X.refreshBuyCards() end
do
local loadedOk, loadedA, loadedB = Storage.loadMap()
local migrated = Storage.migrateLegacy()

local initMsg = "NadiHub siap · B minimize"
local initColor = T.accent
if loadedOk then
    initMsg = string.format("Dimuat: %d waypoint, %d rekaman · NadiHub siap", loadedA, loadedB)
    initColor = T.ok
elseif not Storage.canWrite then
    initMsg = "writefile/readfile tidak tersedia · pakai Export/Import untuk rekaman"
    initColor = T.warn
elseif loadedA == "corrupt" or loadedA == "read" then
    initMsg = "File simpan tidak terbaca, dilewati"
    initColor = T.warn
end

if migrated and migrated > 0 then
    initMsg = string.format("Migrasi: %d rekaman lama dimasukkan ke map ini · NadiHub siap", migrated)
    initColor = T.ok
end

Storage.updateStatus()
showTab("home")
updateAllRows()
refresh()
refreshRec()
toast(initMsg, initColor)
end
