-- NADIHUB · LOADER
-- Satu baris loadstring untuk semua orang.
--   1. Kalau sudah pernah masuk, key tersimpan dipakai otomatis.
--   2. Kalau belum, muncul halaman kecil untuk menempel key.
--   3. Key dicek di endpoint bersama UserId pemakai. Cocok -> paket Lengkap
--      dijalankan. Tidak cocok -> ditolak, dan boleh lanjut pakai paket Sederhana.
-- Key milik orang lain tidak bisa dipakai, karena UserId dikirim otomatis oleh
-- script, bukan diketik pemakai.

local Players = game:GetService("Players")
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local ENDPOINT  = "https://nadihub.tsalsafanany.workers.dev/sc"
local SEDERHANA = "https://raw.githubusercontent.com/TsalsaCok/NadiHub/refs/heads/main/Sederhana.lua"
local KEY_FILE  = "NadiHub_key.txt"
local TOLAK     = "--@NADI-TOLAK"

---------------------------------------------------------------------
-- HTTP + penyimpanan key
---------------------------------------------------------------------
local function ambil(url)
    local ok, res = pcall(function() return game:HttpGet(url, true) end)
    if ok and type(res) == "string" and res ~= "" then return res end
    local req = (syn and syn.request) or (http and http.request) or http_request or request
        or (fluxus and fluxus.request)
    if type(req) == "function" then
        local ok2, r2 = pcall(req, {Url = url, Method = "GET"})
        if ok2 and type(r2) == "table" and type(r2.Body) == "string" and r2.Body ~= "" then
            return r2.Body
        end
    end
    return nil
end

local function bacaKey()
    if type(readfile) ~= "function" then return nil end
    if type(isfile) == "function" then
        local okI, ada = pcall(isfile, KEY_FILE)
        if not okI or not ada then return nil end
    end
    local ok, isi = pcall(readfile, KEY_FILE)
    if ok and type(isi) == "string" then
        isi = string.gsub(isi, "%s", "")
        if isi ~= "" then return isi end
    end
    return nil
end

local function simpanKey(k)
    if type(writefile) == "function" then pcall(writefile, KEY_FILE, k) end
end

local function hapusKey()
    if type(delfile) == "function" then pcall(delfile, KEY_FILE) end
end

local function jalankan(kode, dariMana)
    local f, err = loadstring(kode)
    if not f then
        warn("[NadiHub] " .. dariMana .. " gagal dimuat: " .. tostring(err))
        return false, "script tidak bisa dimuat"
    end
    local ok, e = pcall(f)
    if not ok then
        warn("[NadiHub] " .. dariMana .. " error: " .. tostring(e))
        return false, "script error saat dijalankan"
    end
    return true
end

-- return true kalau paket Lengkap berhasil dijalankan, selain itu false + alasan
local function cobaKey(key)
    key = string.gsub(key or "", "%s", "")
    if key == "" then return false, "key masih kosong" end
    local url = ENDPOINT .. "?key=" .. key .. "&uid=" .. tostring(player.UserId) .. "&t=" .. os.time()
    local body = ambil(url)
    if not body then return false, "tidak bisa menghubungi server, cek koneksi" end
    if string.sub(body, 1, #TOLAK) == TOLAK then
        local pesan = string.match(body, "^%-%-@NADI%-TOLAK ([^\n]*)") or "key ditolak"
        return false, pesan
    end
    simpanKey(key)
    return jalankan(body, "Paket Lengkap")
end

local function jalankanSederhana()
    local body = ambil(SEDERHANA .. "?t=" .. os.time())
    if not body then return false, "paket Sederhana tidak bisa diunduh" end
    return jalankan(body, "Paket Sederhana")
end

---------------------------------------------------------------------
-- HALAMAN KEY
---------------------------------------------------------------------
local function halamanKey(pesanAwal)
    local lama = playerGui:FindFirstChild("NadiHubLoader")
    if lama then lama:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "NadiHubLoader"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 60
    gui.IgnoreGuiInset = true
    gui.Parent = playerGui

    local function baru(kelas, induk, props)
        local o = Instance.new(kelas)
        for k, v in pairs(props) do o[k] = v end
        o.Parent = induk
        return o
    end
    local function sudut(o, r)
        baru("UICorner", o, {CornerRadius = UDim.new(0, r)})
    end

    local kartu = baru("Frame", gui, {
        Size = UDim2.fromOffset(340, 210),
        Position = UDim2.fromScale(0.5, 0.5),
        AnchorPoint = Vector2.new(0.5, 0.5),
        BackgroundColor3 = Color3.fromHex("#0E1A30"),
        BorderSizePixel = 0,
    })
    sudut(kartu, 12)
    baru("UIStroke", kartu, {Color = Color3.fromHex("#1FB6FF"), Thickness = 1.5, Transparency = 0.45})

    baru("TextLabel", kartu, {
        Size = UDim2.new(1, -60, 0, 26),
        Position = UDim2.fromOffset(12, 14),
        BackgroundTransparency = 1,
        Text = "NADIHUB",
        TextColor3 = Color3.fromHex("#1FB6FF"),
        TextSize = 18,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left,
    })

    local btnTutup = baru("TextButton", kartu, {
        Size = UDim2.fromOffset(26, 26),
        Position = UDim2.new(1, -36, 0, 12),
        BackgroundColor3 = Color3.fromHex("#16233B"),
        Text = "X",
        TextColor3 = Color3.fromHex("#FF5C6C"),
        TextSize = 14,
        Font = Enum.Font.GothamBold,
        AutoButtonColor = true,
        BorderSizePixel = 0,
    })
    sudut(btnTutup, 8)
    btnTutup.MouseButton1Click:Connect(function()
        gui:Destroy()
    end)

    baru("TextLabel", kartu, {
        Size = UDim2.new(1, -24, 0, 18),
        Position = UDim2.fromOffset(12, 38),
        BackgroundTransparency = 1,
        Text = "@" .. player.Name .. " · ID " .. tostring(player.UserId),
        TextColor3 = Color3.fromHex("#8FA6C4"),
        TextSize = 11,
        Font = Enum.Font.Code,
        TextXAlignment = Enum.TextXAlignment.Left,
    })

    local kotak = baru("TextBox", kartu, {
        Size = UDim2.new(1, -24, 0, 34),
        Position = UDim2.fromOffset(12, 64),
        BackgroundColor3 = Color3.fromHex("#111B2E"),
        Text = "",
        PlaceholderText = "Tempel key di sini",
        TextColor3 = Color3.fromHex("#E6F1FF"),
        PlaceholderColor3 = Color3.fromHex("#6B7F9C"),
        TextSize = 13,
        Font = Enum.Font.Code,
        ClearTextOnFocus = false,
        BorderSizePixel = 0,
    })
    sudut(kotak, 8)
    baru("UIStroke", kotak, {Color = Color3.fromHex("#1E3350"), Thickness = 1})

    local status = baru("TextLabel", kartu, {
        Size = UDim2.new(1, -24, 0, 30),
        Position = UDim2.fromOffset(12, 102),
        BackgroundTransparency = 1,
        Text = pesanAwal or "Masukkan key paket Lengkap, atau lanjut dengan paket Sederhana.",
        TextColor3 = Color3.fromHex("#8FA6C4"),
        TextSize = 11,
        Font = Enum.Font.Gotham,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
    })

    local function tombol(teks, y, bg, warnaTeks)
        local b = baru("TextButton", kartu, {
            Size = UDim2.new(1, -24, 0, 32),
            Position = UDim2.fromOffset(12, y),
            BackgroundColor3 = bg,
            Text = teks,
            TextColor3 = warnaTeks,
            TextSize = 13,
            Font = Enum.Font.GothamBold,
            AutoButtonColor = true,
            BorderSizePixel = 0,
        })
        sudut(b, 8)
        return b
    end

    local btnMasuk = tombol("MASUK", 136, Color3.fromHex("#1FB6FF"), Color3.fromHex("#06101F"))
    local btnLewat = tombol("Pakai Paket Sederhana", 172, Color3.fromHex("#16233B"), Color3.fromHex("#8FA6C4"))

    local sibuk = false
    local function setStatus(t, warna)
        status.Text = t
        status.TextColor3 = warna or Color3.fromHex("#8FA6C4")
    end

    local function prosesMasuk()
        if sibuk then return end
        sibuk = true
        btnMasuk.Text = "MENGECEK..."
        setStatus("Mengecek key ke server...")
        task.spawn(function()
            local ok, kenapa = cobaKey(kotak.Text)
            if ok then
                gui:Destroy()
                return
            end
            hapusKey()
            sibuk = false
            btnMasuk.Text = "MASUK"
            setStatus("Ditolak: " .. tostring(kenapa), Color3.fromHex("#FF5C6C"))
        end)
    end

    btnMasuk.MouseButton1Click:Connect(prosesMasuk)
    kotak.FocusLost:Connect(function(enter)
        if enter then prosesMasuk() end
    end)

    btnLewat.MouseButton1Click:Connect(function()
        if sibuk then return end
        sibuk = true
        btnLewat.Text = "MEMUAT..."
        task.spawn(function()
            local ok, kenapa = jalankanSederhana()
            if ok then
                gui:Destroy()
                return
            end
            sibuk = false
            btnLewat.Text = "Pakai Paket Sederhana"
            setStatus("Gagal: " .. tostring(kenapa), Color3.fromHex("#FF5C6C"))
        end)
    end)
end

---------------------------------------------------------------------
-- MULAI
---------------------------------------------------------------------
local tersimpan = bacaKey()
if tersimpan then
    local ok, kenapa = cobaKey(tersimpan)
    if ok then return end
    hapusKey()
    halamanKey("Key tersimpan tidak dipakai lagi: " .. tostring(kenapa))
else
    halamanKey(nil)
end
