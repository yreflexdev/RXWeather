-- RX WEATHER - procura servidor com clima (ex.: Aurora), avisa no Discord,
-- executa de novo sozinho ao trocar de servidor e entra em servidor pelo JobId.
-- Jogo: Above | Executor: Xeno

----------------------------------------------------------------
-- LINKS FIXOS (so mudam aqui no codigo; o painel nao edita)
----------------------------------------------------------------
local SCRIPT_URL = "https://raw.githubusercontent.com/yreflexdev/RXHub/main/RXWeather.lua"
local WEBHOOK_URL = "https://discord.com/api/webhooks/1583530181665103993/HNW7wjv6xg1985ldBQTHLqJL5ESg3RVORx5JjrjoqEKTgHukUI53kvzeQ0Jt8QgExkfV" -- cole aqui: "https://discord.com/api/webhooks/..."
local VERSION = "v1.1"

----------------------------------------------------------------
-- ESPERA O JOGO CARREGAR (evita crash ao trocar de servidor)
----------------------------------------------------------------
if not game:IsLoaded() then
    game.Loaded:Wait()
end
local Players = game:GetService("Players")
do
    local t0 = os.clock()
    while os.clock() - t0 < 45 do
        local lp = Players.LocalPlayer
        local char = lp and lp.Character
        if char and char:FindFirstChild("HumanoidRootPart") and lp:FindFirstChildOfClass("PlayerGui") then
            break
        end
        task.wait(0.5)
    end
end

-- carregamento aos poucos: cada etapa grava no RXWeather_log.txt e espera um pouco
local LOG = ""
local function log(msg)
    LOG = LOG .. os.date("%H:%M:%S") .. "  " .. msg .. "\n"
    print("[RX WEATHER] " .. msg)
    if writefile then pcall(writefile, "RXWeather_log.txt", LOG) end
end
local function step(name)
    log("carregando: " .. name)
    task.wait(0.25)
end
log("iniciando " .. "RX WEATHER")
task.wait(1)

-- nao roda duas vezes no mesmo servidor (fila do teleporte + autoexec)
local genv = {}
pcall(function()
    if getgenv then genv = getgenv() end
end)
if genv.RXW_BOOT and os.clock() - genv.RXW_BOOT < 30 then
    return
end
genv.RXW_BOOT = os.clock()
if genv.RXW_Unload then
    pcall(genv.RXW_Unload)
end

step("1/12 servicos e estado")
----------------------------------------------------------------
-- SERVICOS E ESTADO
----------------------------------------------------------------
local Http = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local player = Players.LocalPlayer

local FILE = "RXWeather.json"
local S = {
    target = "Aurora",     -- clima procurado
    hunting = false,       -- procurando (continua depois do teleporte)
    keepGoing = false,     -- depois de achar, continua trocando
    waitTime = 10,         -- espera maxima o clima aparecer (s)
    autoExec = true,       -- roda de novo ao trocar de servidor
    execDelay = 12,        -- espera no servidor novo antes de rodar (s)
    onFound = true,        -- webhook quando achar
    onEach = false,        -- webhook de cada servidor checado
    mention = false,       -- @everyone
    visited = {},          -- servidores ja vistos (nao volta neles)
    history = {},          -- ultimos servidores checados
    found = {},            -- servidores onde achou
}

pcall(function()
    if isfile and readfile and isfile(FILE) then
        local d = Http:JSONDecode(readfile(FILE))
        if type(d) == "table" then
            for k, v in pairs(d) do
                if S[k] ~= nil and type(v) == type(S[k]) then S[k] = v end
            end
        end
    end
end)

local function save()
    if not writefile then return end
    pcall(function() writefile(FILE, Http:JSONEncode(S)) end)
end

local unloaded = false
local connections = {}
local function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(connections, c)
    return c
end

local UI = {}          -- referencias da tela
local function setStatus(text)
    if UI.status then UI.status.Text = text end
end

step("2/12 leitura do clima")
----------------------------------------------------------------
-- CLIMA: texto no topo da tela do jogo (AboveTopStrip.Stats.*.Weather)
----------------------------------------------------------------
local function readWeather()
    local pg = player:FindFirstChildOfClass("PlayerGui")
    local strip = pg and pg:FindFirstChild("AboveTopStrip")
    local stats = strip and strip:FindFirstChild("Stats")
    if stats then
        for _, f in ipairs(stats:GetChildren()) do
            local lbl = f:FindFirstChild("Weather")
            if lbl and lbl:IsA("TextLabel") and lbl.Text ~= "" then
                return lbl.Text
            end
        end
        local lbl = stats:FindFirstChild("Weather", true)
        if lbl and lbl:IsA("TextLabel") and lbl.Text ~= "" then
            return lbl.Text
        end
    end
    return nil
end

local function isTarget(weather)
    return weather ~= nil and S.target ~= "" and weather:lower():find(S.target:lower(), 1, true) ~= nil
end

step("3/12 auto executar")
----------------------------------------------------------------
-- AUTO EXECUTAR (queue_on_teleport)
----------------------------------------------------------------
local queued = false
local function queueFn()
    return queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
        or (fluxus and fluxus.queue_on_teleport)
end

local function queueSelf(force)
    if queued or not S.autoExec then return queued end
    local q = queueFn()
    if not q then return false end
    local src
    if SCRIPT_URL:match("^https?://") then
        src = string.format('local ok, s = pcall(function() return game:HttpGet(%q .. "?t=" .. tostring(tick())) end)', SCRIPT_URL)
    elseif isfile and isfile("RXWeather.lua") then
        src = 'local ok, s = pcall(readfile, "RXWeather.lua")'
    else
        return false
    end
    local code = table.concat({
        "task.spawn(function()",
        " if not game:IsLoaded() then game.Loaded:Wait() end",
        " local P = game:GetService('Players')",
        " local t0 = os.clock()",
        " repeat task.wait(0.5)",
        "  local lp = P.LocalPlayer",
        "  local c = lp and lp.Character",
        " until (c and c:FindFirstChild('HumanoidRootPart') and lp:FindFirstChildOfClass('PlayerGui')) or os.clock() - t0 > 60",
        " task.wait(" .. tostring(S.execDelay) .. ")",
        " " .. src,
        " if ok and type(s) == 'string' then",
        "  local f, e = loadstring(s)",
        "  if f then pcall(f) else warn('[RX WEATHER] erro: ' .. tostring(e)) end",
        " else warn('[RX WEATHER] nao baixou o script') end",
        "end)",
    }, "\n")
    log("fila do proximo servidor")
    queued = pcall(q, code)
    return queued
end

-- a fila e feita so na hora de trocar de servidor (botao/procura/entrar),
-- sem ficar escutando o teleporte o tempo todo

step("4/12 webhook")
----------------------------------------------------------------
-- WEBHOOK (Discord)
----------------------------------------------------------------
local function requestFn()
    return (syn and syn.request) or http_request or request or (http and http.request)
        or (fluxus and fluxus.request)
end

local function joinCode(placeId, jobId)
    return string.format('game:GetService("TeleportService"):TeleportToPlaceInstance(%d,\'%s\')',
        placeId or game.PlaceId, jobId or game.JobId)
end

-- formato do Roblox; quem escolhe o servidor e o gameInstanceId (JobId)
local function browserLink(placeId, jobId)
    return string.format(
        "https://play.roblox.com/games/start?placeId=%d&gameInstanceId=%s&joinAttemptId=%s&showedMaturityRating=true",
        placeId or game.PlaceId, jobId or game.JobId, Http:GenerateGUID(false):lower())
end

local function sendWebhook(title, color, weather)
    if not WEBHOOK_URL:match("^https://[%w%.]*discord[%w%.]*%.com/api/webhooks/") then
        setStatus("Webhook sem link: coloque em WEBHOOK_URL no começo do script")
        return false
    end
    local req = requestFn()
    if not req then
        setStatus("O executor não tem request() para o webhook")
        return false
    end
    local job = game.JobId
    local body = {
        content = S.mention and "@everyone" or nil,
        embeds = {{
            title = title,
            color = color,
            fields = {
                {name = "🔗 Join Server", value = "```lua\n" .. joinCode(game.PlaceId, job) .. "\n```"},
                {name = "🌌 Clima", value = "`" .. tostring(weather or "?") .. "`", inline = true},
                {name = "👥 Jogadores", value = "`" .. #Players:GetPlayers() .. "/" .. Players.MaxPlayers .. "`", inline = true},
                {name = "🆔 JobId", value = "`" .. job .. "`"},
                {name = "🌐 Link", value = browserLink(game.PlaceId, job)},
            },
            footer = {text = "RX WEATHER | Webhook"},
            timestamp = DateTime.now():ToIsoDate(),
        }},
    }
    local ok, res = pcall(req, {
        Url = WEBHOOK_URL, Method = "POST",
        Headers = {["Content-Type"] = "application/json"},
        Body = Http:JSONEncode(body),
    })
    local code = ok and type(res) == "table" and (res.StatusCode or res.Status) or nil
    if ok and (not code or (tonumber(code) and tonumber(code) < 300)) then
        return true
    end
    setStatus("Webhook falhou: " .. tostring(code or res))
    return false
end

step("5/12 entrar em servidor")
----------------------------------------------------------------
-- ENTRAR EM SERVIDOR (JobId, codigo do webhook ou link)
----------------------------------------------------------------
local UUID = "%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x"

local function joinServer(text)
    text = text or ""
    -- no link do navegador o servidor e o gameInstanceId (o joinAttemptId nao serve)
    local job = text:match("gameInstanceId=(" .. UUID .. ")")
    if not job and not text:find("joinAttemptId", 1, true) then
        job = text:match(UUID)
    end
    local place = tonumber(text:match("TeleportToPlaceInstance%(%s*(%d+)") or text:match("placeId=(%d+)") or "")
        or game.PlaceId
    if not job then
        setStatus("Não achei o JobId nesse texto")
        return
    end
    if job == game.JobId then
        setStatus("Você já está nesse servidor")
        return
    end
    queueSelf(true)
    setStatus("Entrando no servidor " .. job:sub(1, 8) .. "...")
    local ok, err = pcall(function()
        TeleportService:TeleportToPlaceInstance(place, job, player)
    end)
    if not ok then setStatus("Falhou: " .. tostring(err)) end
end

connect(TeleportService.TeleportInitFailed, function(plr, result, msg)
    if plr == player then
        setStatus("Não entrou: " .. tostring(result) .. " (" .. tostring(msg) .. ")")
    end
end)

step("6/12 trocar de servidor")
----------------------------------------------------------------
-- TROCAR DE SERVIDOR (servidores publicos que ainda nao visitou)
----------------------------------------------------------------
local function pickServer()
    local seen = {}
    for _, id in ipairs(S.visited) do seen[id] = true end
    local cursor, options = nil, {}
    for _ = 1, 5 do
        local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&limit=100%s",
            game.PlaceId, math.random() < 0.5 and "Asc" or "Desc", cursor and ("&cursor=" .. cursor) or "")
        local ok, body = pcall(function() return game:HttpGet(url) end)
        if not ok then break end
        local ok2, data = pcall(function() return Http:JSONDecode(body) end)
        if not ok2 or type(data) ~= "table" or type(data.data) ~= "table" then break end
        for _, sv in ipairs(data.data) do
            if sv.id ~= game.JobId and not seen[sv.id]
                and (tonumber(sv.playing) or 0) < (tonumber(sv.maxPlayers) or 0) - 1 then
                table.insert(options, sv.id)
            end
        end
        if #options >= 15 or not data.nextPageCursor then break end
        cursor = data.nextPageCursor
    end
    if #options == 0 then return nil end
    return options[math.random(1, #options)]
end

local hopping = false
local function hop(manual)
    if hopping then return end
    hopping = true
    for attempt = 1, 6 do
        if unloaded then break end
        local id = pickServer()
        if not id then
            setStatus("Nenhum servidor livre (tentativa " .. attempt .. "), tentando de novo...")
            task.wait(5)
        else
            table.insert(S.visited, id)
            while #S.visited > 300 do table.remove(S.visited, 1) end
            save()
            local q = queueSelf(true)
            setStatus("Trocando para " .. id:sub(1, 8) .. "..." ..
                (q and "" or "\n(sem queue_on_teleport: use a pasta autoexec)"))
            pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, id, player) end)
            task.wait(10) -- ainda aqui = o teleporte falhou
        end
        if not S.hunting and not manual then break end
    end
    hopping = false
end

step("7/12 procura")
----------------------------------------------------------------
-- PROCURA
----------------------------------------------------------------
local function addHistory(weather)
    table.insert(S.history, {job = game.JobId, weather = weather or "?", t = os.date("%H:%M")})
    while #S.history > 50 do table.remove(S.history, 1) end
    if UI.refresh then pcall(UI.refresh) end
end

local function notifyFound(weather)
    table.insert(S.found, {job = game.JobId, place = game.PlaceId, weather = weather, t = os.date("%d/%m %H:%M")})
    while #S.found > 20 do table.remove(S.found, 1) end
    save()
    if S.onFound then task.spawn(sendWebhook, "🌌 " .. tostring(weather) .. " encontrado!", 0x57F287, weather) end
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification",
            {Title = "RX WEATHER", Text = tostring(weather) .. " neste servidor!", Duration = 15})
    end)
    pcall(function()
        local s = Instance.new("Sound")
        s.SoundId = "rbxassetid://9118823101"
        s.Volume = 1
        s.Parent = workspace.CurrentCamera
        s:Play()
        game:GetService("Debris"):AddItem(s, 5)
    end)
    if UI.refresh then pcall(UI.refresh) end
end

local running = false
local function hunt()
    if running then return end
    running = true
    local t0 = os.clock()
    while S.hunting and not unloaded do
        local weather = readWeather()
        if isTarget(weather) then
            addHistory(weather)
            notifyFound(weather)
            setStatus("ACHOU " .. weather .. "!")
            if not S.keepGoing then
                S.hunting = false
                if UI.huntToggle then UI.huntToggle.set(false, true) end
                save()
                break
            end
            table.insert(S.visited, game.JobId)
            save()
            task.wait(4) -- deixa o webhook sair
            hop(false)
            t0 = os.clock()
        else
            -- o clima ja apareceu (e nao e o procurado) ou o tempo acabou: troca
            local elapsed = os.clock() - t0
            if (weather and elapsed >= 2) or elapsed >= S.waitTime then
                addHistory(weather)
                if S.onEach then task.spawn(sendWebhook, "Servidor checado", 0x5865F2, weather) end
                table.insert(S.visited, game.JobId)
                save()
                hop(false)
                t0 = os.clock()
            else
                setStatus(string.format("Procurando %s... aqui: %s (%.0fs)", S.target, weather or "?",
                    S.waitTime - elapsed))
            end
        end
        task.wait(1)
    end
    running = false
end

step("8/12 janela")
----------------------------------------------------------------
-- TELA
----------------------------------------------------------------
local C = {
    bg = Color3.fromRGB(17, 19, 27), header = Color3.fromRGB(26, 29, 41),
    item = Color3.fromRGB(31, 35, 49), hover = Color3.fromRGB(39, 44, 61),
    stroke = Color3.fromRGB(48, 54, 74), accent = Color3.fromRGB(92, 140, 255),
    accent2 = Color3.fromRGB(150, 110, 255), on = Color3.fromRGB(72, 199, 128),
    off = Color3.fromRGB(64, 70, 90), danger = Color3.fromRGB(205, 70, 80),
    text = Color3.fromRGB(236, 239, 247), sub = Color3.fromRGB(150, 160, 185),
}

local function corner(o, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r or 8)
    c.Parent = o
end
local function stroke(o, color, t)
    local s = Instance.new("UIStroke")
    s.Color = color or C.stroke
    s.Thickness = t or 1
    s.Parent = o
end
local function tween(o, props)
    TweenService:Create(o, TweenInfo.new(0.15), props):Play()
end

local gui = Instance.new("ScreenGui")
gui.Name = "RXWeather"
gui.ResetOnSpawn = false
gui.DisplayOrder = 50
do
    local pg = player:WaitForChild("PlayerGui")
    local old = pg:FindFirstChild("RXWeather")
    if old then old:Destroy() end
    gui.Parent = pg
end

local win = Instance.new("Frame")
win.Size = UDim2.fromOffset(330, 420)
win.Position = UDim2.new(0.5, -165, 0, 70)
win.BackgroundColor3 = C.bg
win.Parent = gui
corner(win, 12)
stroke(win)

local header = Instance.new("TextButton")
header.Size = UDim2.new(1, 0, 0, 40)
header.BackgroundColor3 = C.header
header.Text = ""
header.AutoButtonColor = false
header.Parent = win
corner(header, 12)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -90, 1, 0)
title.Position = UDim2.fromOffset(12, 0)
title.BackgroundTransparency = 1
title.Text = "RX WEATHER  ·  " .. VERSION
title.TextColor3 = C.text
title.Font = Enum.Font.GothamBlack
title.TextSize = 13
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = header

local function headerButton(text, x)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(26, 26)
    b.Position = UDim2.new(1, x, 0.5, -13)
    b.BackgroundColor3 = C.item
    b.Text = text
    b.TextColor3 = C.text
    b.Font = Enum.Font.GothamBold
    b.TextSize = 13
    b.AutoButtonColor = false
    b.Parent = header
    corner(b, 7)
    return b
end

local body = Instance.new("ScrollingFrame")
body.Size = UDim2.new(1, -16, 1, -50)
body.Position = UDim2.fromOffset(8, 46)
body.BackgroundTransparency = 1
body.BorderSizePixel = 0
body.ScrollBarThickness = 4
body.ScrollBarImageColor3 = C.accent
body.CanvasSize = UDim2.new()
body.AutomaticCanvasSize = Enum.AutomaticSize.Y
body.Parent = win
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = body

local order = 0
local function nextOrder()
    order += 1
    return order
end

local function section(text)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, -6, 0, 20)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = C.accent
    l.Font = Enum.Font.GothamBold
    l.TextSize = 11
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.LayoutOrder = nextOrder()
    l.Parent = body
end

local function info(text, color)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, -6, 0, 0)
    l.AutomaticSize = Enum.AutomaticSize.Y
    l.BackgroundColor3 = C.item
    l.Text = text
    l.TextColor3 = color or C.sub
    l.Font = Enum.Font.Gotham
    l.TextSize = 11
    l.TextWrapped = true
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.LayoutOrder = nextOrder()
    l.Parent = body
    corner(l, 6)
    local p = Instance.new("UIPadding")
    p.PaddingTop, p.PaddingBottom = UDim.new(0, 6), UDim.new(0, 6)
    p.PaddingLeft, p.PaddingRight = UDim.new(0, 8), UDim.new(0, 8)
    p.Parent = l
    return l
end

local function toggle(text, value, callback)
    local row = Instance.new("TextButton")
    row.Size = UDim2.new(1, -6, 0, 30)
    row.BackgroundColor3 = C.item
    row.Text = ""
    row.AutoButtonColor = false
    row.LayoutOrder = nextOrder()
    row.Parent = body
    corner(row, 7)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, -60, 1, 0)
    l.Position = UDim2.fromOffset(10, 0)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = C.text
    l.Font = Enum.Font.GothamMedium
    l.TextSize = 11
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.Parent = row
    local track = Instance.new("Frame")
    track.Size = UDim2.fromOffset(36, 18)
    track.Position = UDim2.new(1, -46, 0.5, -9)
    track.Parent = row
    corner(track, 9)
    local knob = Instance.new("Frame")
    knob.Size = UDim2.fromOffset(14, 14)
    knob.BackgroundColor3 = Color3.new(1, 1, 1)
    knob.Parent = track
    corner(knob, 7)
    local state = value
    local ctl = {}
    local function render()
        track.BackgroundColor3 = state and C.on or C.off
        knob.Position = state and UDim2.new(1, -16, 0.5, -7) or UDim2.new(0, 2, 0.5, -7)
    end
    function ctl.set(v, silent)
        state = v
        render()
        if not silent then callback(v) end
    end
    function ctl.get() return state end
    connect(row.MouseButton1Click, function() ctl.set(not state) end)
    render()
    return ctl
end

local function input(text, value, callback)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, -6, 0, 30)
    row.BackgroundColor3 = C.item
    row.LayoutOrder = nextOrder()
    row.Parent = body
    corner(row, 7)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, -120, 1, 0)
    l.Position = UDim2.fromOffset(10, 0)
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = C.text
    l.Font = Enum.Font.GothamMedium
    l.TextSize = 11
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.Parent = row
    local box = Instance.new("TextBox")
    box.Size = UDim2.fromOffset(104, 22)
    box.Position = UDim2.new(1, -110, 0.5, -11)
    box.BackgroundColor3 = C.bg
    box.Text = tostring(value)
    box.TextColor3 = C.text
    box.Font = Enum.Font.GothamBold
    box.TextSize = 11
    box.ClearTextOnFocus = false
    box.Parent = row
    corner(box, 6)
    connect(box.FocusLost, function() callback(box.Text, box) end)
    return box
end

local function button(text, color, callback)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -6, 0, 30)
    b.BackgroundColor3 = color or C.item
    b.Text = text
    b.TextColor3 = C.text
    b.Font = Enum.Font.GothamBold
    b.TextSize = 11
    b.AutoButtonColor = true
    b.LayoutOrder = nextOrder()
    b.Parent = body
    corner(b, 7)
    connect(b.MouseButton1Click, function() task.spawn(callback) end)
    return b
end

step("9/12 painel: clima e procura")
-- conteudo
section("CLIMA")
UI.now = info("Clima aqui: ...", C.text)
UI.status = info("Pronto", C.on)

section("PROCURAR")
input("Clima procurado", S.target, function(t, box)
    if t ~= "" then S.target = t end
    box.Text = S.target
    save()
end)
UI.huntToggle = toggle("Procurar (troca de servidor sozinho)", S.hunting, function(v)
    S.hunting = v
    save()
    if v then task.spawn(hunt) else setStatus("Procura desligada") end
end)
toggle("Continuar trocando depois de achar", S.keepGoing, function(v) S.keepGoing = v save() end)
input("Esperar o clima no máximo (s)", S.waitTime, function(t, box)
    local n = tonumber(t)
    if n and n >= 3 and n <= 120 then S.waitTime = n end
    box.Text = tostring(S.waitTime)
    save()
end)
button("TROCAR DE SERVIDOR AGORA", nil, function() hop(true) end)
button("LIMPAR SERVIDORES VISITADOS", C.danger, function()
    S.visited, S.history = {}, {}
    save()
    if UI.refresh then UI.refresh() end
end)

step("10/12 painel: discord e servidores")
section("DISCORD")
info(WEBHOOK_URL ~= "" and "Webhook: configurado no script" or
    "Webhook: sem link (coloque em WEBHOOK_URL no começo do script)", WEBHOOK_URL ~= "" and C.on or C.danger)
toggle("Avisar quando achar", S.onFound, function(v) S.onFound = v save() end)
toggle("Avisar também cada servidor checado", S.onEach, function(v) S.onEach = v save() end)
toggle("Marcar @everyone", S.mention, function(v) S.mention = v save() end)
button("TESTAR WEBHOOK", C.accent, function()
    if sendWebhook("Teste - servidor atual", 0xFEE75C, readWeather()) then setStatus("Webhook enviado") end
end)

section("ENTRAR EM SERVIDOR")
local joinBox = input("JobId, código ou link", "", function() end)
joinBox.PlaceholderText = "cole aqui"
button("ENTRAR", C.on, function() joinServer(joinBox.Text) end)
button("COLAR E ENTRAR", nil, function()
    local ok, t = pcall(function() return getclipboard and getclipboard() end)
    if ok and type(t) == "string" and t ~= "" then
        joinBox.Text = t
        joinServer(t)
    else
        setStatus("O executor não deixa ler a área de transferência: cole no campo")
    end
end)
button("COPIAR CÓDIGO DESTE SERVIDOR", nil, function()
    if setclipboard then pcall(setclipboard, joinCode()) setStatus("Código copiado") end
end)

step("11/12 painel: auto executar e listas")
section("AUTO EXECUTAR")
toggle("Executar de novo ao trocar de servidor", S.autoExec, function(v) S.autoExec = v save() end)
input("Esperar no servidor novo (s)", S.execDelay, function(t, box)
    local n = tonumber(t)
    if n and n >= 0 and n <= 60 then S.execDelay = n end
    box.Text = tostring(S.execDelay)
    save()
end)
info(queueFn() and ("Link do script (fixo): " .. SCRIPT_URL)
    or "Seu executor não tem queue_on_teleport: coloque o loadstring na pasta autoexec do Xeno.",
    queueFn() and C.sub or C.danger)

section("ENCONTRADOS")
UI.foundLabel = info("Nenhum ainda")
section("ÚLTIMOS SERVIDORES")
UI.historyLabel = info("Nenhum ainda")

function UI.refresh()
    local f = {}
    for i = #S.found, math.max(1, #S.found - 7), -1 do
        local e = S.found[i]
        table.insert(f, string.format("%s  %s  %s", e.t or "", tostring(e.weather), (e.job or ""):sub(1, 8)))
    end
    UI.foundLabel.Text = #f > 0 and table.concat(f, "\n") or "Nenhum ainda"
    local h = {"Checados: " .. #S.history}
    for i = #S.history, math.max(1, #S.history - 7), -1 do
        local e = S.history[i]
        table.insert(h, string.format("%s  %s  %s", e.t or "", (e.job or ""):sub(1, 8), tostring(e.weather)))
    end
    UI.historyLabel.Text = table.concat(h, "\n")
end
UI.refresh()

step("12/12 botoes e minimizar")
-- botoes do topo: X fecha (2 cliques), - minimiza para um quadradinho
local function unload()
    if unloaded then return end
    unloaded = true
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    pcall(function() gui:Destroy() end)
    genv.RXW_Unload = nil
end
genv.RXW_Unload = unload

local closeBtn = headerButton("X", -34)
local confirmUntil = 0
connect(closeBtn.MouseButton1Click, function()
    if os.clock() < confirmUntil then unload() return end
    confirmUntil = os.clock() + 2.5
    closeBtn.Text = "?"
    closeBtn.BackgroundColor3 = C.danger
    task.delay(2.5, function()
        if closeBtn.Parent and os.clock() >= confirmUntil then
            closeBtn.Text = "X"
            closeBtn.BackgroundColor3 = C.item
        end
    end)
end)

local minBtn = headerButton("-", -64)
local mini = Instance.new("TextButton")
mini.AnchorPoint = Vector2.new(0.5, 0)
mini.Position = UDim2.new(0.5, 60, 0, 6) -- em cima, ao lado do meio (o RX HUB fica no meio)
mini.Size = UDim2.fromOffset(42, 42)
mini.BackgroundColor3 = Color3.new(1, 1, 1)
mini.Text = "☁"
mini.TextColor3 = Color3.new(1, 1, 1)
mini.Font = Enum.Font.GothamBlack
mini.TextSize = 18
mini.AutoButtonColor = false
mini.Visible = false
mini.Parent = gui
corner(mini, 12)
local grad = Instance.new("UIGradient")
grad.Color = ColorSequence.new(C.accent, C.accent2)
grad.Rotation = 45
grad.Parent = mini

local function minimize() win.Visible = false mini.Visible = true end
local function restore() mini.Visible = false win.Visible = true end
connect(minBtn.MouseButton1Click, minimize)

-- arrastar a janela pelo topo e o quadradinho (clique rapido abre)
local function draggable(handle, target, onClick)
    local drag, start, pos, moved = false, nil, nil, false
    connect(handle.InputBegan, function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            drag, start, pos, moved = true, i.Position, target.Position, false
        end
    end)
    connect(UIS.InputChanged, function(i)
        if drag and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - start
            if d.Magnitude > 4 then moved = true end
            target.Position = UDim2.new(pos.X.Scale, pos.X.Offset + d.X, pos.Y.Scale, pos.Y.Offset + d.Y)
        end
    end)
    connect(UIS.InputEnded, function(i)
        if drag and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            drag = false
            if not moved and onClick then onClick() end
        end
    end)
end
draggable(header, win, nil)
draggable(mini, mini, restore)

-- comeca minimizado se estiver procurando (para nao atrapalhar)
if S.hunting then minimize() end

----------------------------------------------------------------
-- LOOP DO PAINEL + CONTINUA A PROCURA DEPOIS DO TELEPORTE
----------------------------------------------------------------
task.spawn(function()
    task.wait(3)
    while not unloaded do
        UI.now.Text = "Clima aqui: " .. (readWeather() or "não detectado") .. "   •   procurado: " .. S.target
        task.wait(2)
    end
end)

if S.hunting then
    task.delay(3, hunt)
end

log(VERSION .. " carregado")
