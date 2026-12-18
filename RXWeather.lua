-- RX WEATHER - procura servidor com clima (ex.: Aurora), avisa no Discord,
-- executa de novo sozinho ao trocar de servidor e entra em servidor pelo JobId.
-- Jogo: Above | Executor: Xeno

----------------------------------------------------------------
-- LINKS FIXOS (so mudam aqui no codigo; o painel nao edita)
----------------------------------------------------------------
local SCRIPT_URL = "https://raw.githubusercontent.com/yreflexdev/RXWeather/main/RXWeather.lua"
local WEBHOOK_URL = "https://discord.com/api/webhooks/1583530181665103993/HNW7wjv6xg1985ldBQTHLqJL5ESg3RVORx5JjrjoqEKTgHukUI53kvzeQ0Jt8QgExkfV"
local VERSION = "v2.5"

----------------------------------------------------------------
-- PROTECAO 1: uma execucao por vez (autoexec + fila + manual ao mesmo tempo)
----------------------------------------------------------------
do
    local ok, g = pcall(function() return getgenv and getgenv() end)
    if ok and type(g) == "table" then
        local lock = g.RXW_LOADING
        -- outra copia esta carregando agora (ha menos de 60s): esta para aqui
        if lock and lock.job == game.JobId and os.clock() - lock.t < 60 then
            return
        end
        g.RXW_LOADING = {job = game.JobId, t = os.clock()}
    end
end

----------------------------------------------------------------
-- PROTECAO 2: detecta crash da vez anterior (arquivo de fase)
-- boot -> ready -> teleport. Se a ultima vez ficou em "boot", o jogo fechou
-- no meio do carregamento: entra em MODO SEGURO.
----------------------------------------------------------------
local PHASE_FILE = "RXWeather_fase.json"
local crashes = 0
local teleCrash = false
pcall(function()
    local okr, raw = pcall(readfile, PHASE_FILE)
    if okr and type(raw) == "string" and raw ~= "" then
        local d = game:GetService("HttpService"):JSONDecode(raw)
        if type(d) == "table" then
            crashes = tonumber(d.crashes) or 0
            local recent = os.time() - (tonumber(d.t) or 0) < 300
            if d.phase == "boot" and recent then
                crashes += 1
            elseif d.phase == "teleport" and recent and d.target and d.target ~= game.JobId then
                -- ia para outro servidor mas voltou num servidor diferente do destino:
                -- o jogo fechou na hora do teleporte
                crashes += 1
                teleCrash = true
            else
                crashes = 0
            end
        end
    end
end)
local function setPhase(phase, target)
    pcall(function()
        writefile(PHASE_FILE, game:GetService("HttpService"):JSONEncode(
            {phase = phase, t = os.time(), crashes = crashes, target = target}))
    end)
end
local SAFE = crashes >= 1 -- modo seguro: mais espera, menos coisas ao carregar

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
        local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
        -- AboveTopStrip = barra do topo do proprio jogo: so aparece com o jogo pronto
        if char and char:FindFirstChild("HumanoidRootPart") and pg and pg:FindFirstChild("AboveTopStrip") then
            break
        end
        task.wait(0.5)
    end
    -- PROTECAO 3: espera extra (maior no modo seguro)
    task.wait(SAFE and 8 or 2)
end
setPhase("boot")

-- carregamento leve: so pequenas pausas entre as partes
local function log(msg)
    print("[RX WEATHER] " .. msg)
end
local function step()
    task.wait(SAFE and 0.3 or 0.05)
end

-- nao roda duas vezes NESTE servidor (fila do teleporte + autoexec).
-- Antes usava um tempo guardado no executor, que continua entre servidores
-- e fazia o script NAO rodar no servidor novo. Agora olha a propria tela:
-- cada servidor tem um PlayerGui novo.
local genv = {}
pcall(function()
    if getgenv then genv = getgenv() end
end)
do
    local pg = Players.LocalPlayer:WaitForChild("PlayerGui", 20)
    local old = pg and pg:FindFirstChild("RXWeather")
    if old then
        local started = old:GetAttribute("startedAt")
        if old:GetAttribute("jobId") == game.JobId and old:GetAttribute("version") == VERSION
            and started and os.clock() - started < 20 then
            return -- acabou de carregar aqui (autoexec + fila ao mesmo tempo)
        end
    end
end
if genv.RXW_Unload then
    pcall(genv.RXW_Unload)
end

step()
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
    useQueue = false,      -- queue_on_teleport do Xeno crasha no teleporte: use a pasta autoexec
    execDelay = 25,        -- espera no servidor novo antes de rodar (s) (maior = menos crash)
    settle = 2,            -- depois que o clima aparece, espera isso antes de decidir (s)
    hopDelay = 0,          -- pausa antes de cada troca de servidor (s)
    minFree = 2,           -- vagas livres minimas no servidor escolhido
    onFound = true,        -- webhook quando achar
    onEach = false,        -- webhook de cada servidor checado
    mention = false,       -- @everyone
    visited = {},          -- servidores ja vistos (nao volta neles)
    history = {},          -- ultimos servidores checados
    found = {},            -- servidores onde achou
}

-- valores padrao desta versao (para o reset unico abaixo)
local DEFAULTS = {}
for k, v in pairs(S) do
    if type(v) ~= "table" then DEFAULTS[k] = v end
end

-- carrega tudo que foi salvo (sem depender de isfile, que alguns executores nao tem)
S.cfgVer = 0
S.winX, S.winY = -1, -1     -- posicao da janela (-1 = padrao)
S.joinText = ""             -- ultimo JobId/link colado
S.savedAt = 0               -- quando salvou (o mais novo entre arquivo e memoria vence)
pcall(function()
    local ok, raw = pcall(readfile, FILE)
    if not ok or type(raw) ~= "string" or raw == "" then return end
    local d = Http:JSONDecode(raw)
    if type(d) == "table" then
        for k, v in pairs(d) do
            if S[k] ~= nil and type(v) == type(S[k]) then S[k] = v end
        end
    end
end)

-- backup na memoria do Xeno (continua entre servidores): usado se o arquivo nao abrir
pcall(function()
    local g = getgenv and getgenv()
    local mem = g and g.RXW_SETTINGS
    if type(mem) == "table" and (tonumber(mem.savedAt) or 0) > (tonumber(S.savedAt) or 0) then
        for k, v in pairs(mem) do
            if S[k] ~= nil and type(v) == type(S[k]) then S[k] = v end
        end
    end
end)

-- so na primeira vez com esta versao: a espera antiga (12s) sobe para 25s.
-- Depois disso vale o que voce escolher (antes isso resetava todo carregamento).
-- PROTECAO 4: depois de crash, espera mais para executar; com 2+ crashes seguidos
-- desliga a fila do executor (o queue_on_teleport do Xeno e o suspeito principal)
if SAFE then
    if (tonumber(S.execDelay) or 0) < 40 then S.execDelay = 40 end
    -- crash na hora do teleporte = queue_on_teleport do Xeno: desliga na hora
    if crashes >= 2 or teleCrash then S.useQueue = false end
end

local CFG_VERSION = 4
if S.cfgVer == 3 then
    -- da 3 para a 4 so desliga a fila (o resto que voce editou continua)
    S.useQueue = false
    S.cfgVer = 4
end
if S.cfgVer < CFG_VERSION then
    -- atualizacao: todos os valores voltam para os novos padroes UMA vez
    -- (servidores visitados/historico continuam). Depois disso, o que voce editar fica salvo.
    for k, v in pairs(DEFAULTS) do S[k] = v end
    S.winX, S.winY, S.joinText = -1, -1, ""
    S.cfgVer = CFG_VERSION
end

-- salva no arquivo do executor (pasta workspace do Xeno): RXWeather.json
local saveQueued = false
local function saveNow()
    S.savedAt = os.time()
    pcall(function()
        local g = getgenv and getgenv()
        if g then
            local copy = {}
            for k, v in pairs(S) do copy[k] = v end
            g.RXW_SETTINGS = copy
        end
    end)
    if not writefile then return false end
    local ok = pcall(function() writefile(FILE, Http:JSONEncode(S)) end)
    return ok
end
local function save()
    -- junta varias mudancas seguidas numa gravacao so
    if saveQueued then return end
    saveQueued = true
    task.delay(0.3, function()
        saveQueued = false
        saveNow()
    end)
end

local unloaded = false
task.defer(saveNow)
local connections = {}
local function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(connections, c)
    return c
end

local UI = {}          -- referencias da tela
local function setStatus(text)
    UI.msg = text
    if UI.status then
        UI.status.Text = "Clima aqui: " .. tostring(UI.weather or "?") .. "\n" .. text
    end
end

step()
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

step()
----------------------------------------------------------------
-- AUTO EXECUTAR (queue_on_teleport)
----------------------------------------------------------------
local queued = false
local function queueFn()
    return queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
        or (fluxus and fluxus.queue_on_teleport)
end

local CACHE = "RXWeather_cache.lua"

local function queueSelf(force)
    if queued or not S.autoExec or not S.useQueue then return queued end
    local q = queueFn()
    if not q then return false end
    -- primeiro a copia salva no PC (nao precisa de internet no meio do carregamento);
    -- se nao tiver, baixa do GitHub
    -- (copia de outra versao e ignorada: uma copia velha voltava os valores salvos)
    -- sempre a versao mais nova do GitHub; a copia do PC so se a internet falhar
    local src = string.format(
        'local ok, s = pcall(function() return game:HttpGet(%q .. "?t=" .. tostring(tick())) end) ' ..
        'if not ok or type(s) ~= "string" or not s:find("RX WEATHER", 1, true) then ok, s = pcall(readfile, %q) end',
        SCRIPT_URL, CACHE)
    local code = table.concat({
        "task.spawn(function()",
        " if not game:IsLoaded() then game.Loaded:Wait() end",
        " local P = game:GetService('Players')",
        " local t0 = os.clock()",
        " repeat task.wait(0.5)",
        "  local lp = P.LocalPlayer",
        "  local c = lp and lp.Character",
        "  local pg = lp and lp:FindFirstChildOfClass('PlayerGui')",
        " until (c and c:FindFirstChild('HumanoidRootPart') and pg and pg:FindFirstChild('AboveTopStrip')) or os.clock() - t0 > 90",
        -- le a espera salva na hora (vale mesmo se mudar depois de preparar)
        " local d = " .. tostring(S.execDelay),
        " pcall(function() d = tonumber(game:GetService('HttpService'):JSONDecode(readfile('RXWeather.json')).execDelay) or d end)",
        " task.wait(d)",
        -- PROTECAO 9: ja abriu por outro caminho (autoexec)? nao baixa de novo
        " local pg2 = P.LocalPlayer and P.LocalPlayer:FindFirstChildOfClass('PlayerGui')",
        " if pg2 and pg2:FindFirstChild('RXWeather') then return end",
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

step()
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

step()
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
    setStatus("Entrando no servidor " .. job:sub(1, 8) .. "...")
    task.spawn(function()
        if not safeTeleport(place, job) then setStatus("Não deu para entrar nesse servidor") end
    end)
end

local teleporting = false
local teleFailed = false
connect(TeleportService.TeleportInitFailed, function(plr, result, msg)
    if plr == player then
        teleporting = false
        teleFailed = true
        setStatus("Não entrou: " .. tostring(result) .. " (" .. tostring(msg) .. ")")
    end
end)

-- um teleporte por vez; espera ate 25s pelo resultado antes de tentar outro
-- PROTECAO 7: no maximo 1 teleporte a cada 8s e 6 por minuto (o Roblox limita)
local teleTimes = {}
local function teleportAllowed()
    local now = os.clock()
    local recent = {}
    for _, t in ipairs(teleTimes) do
        if now - t < 60 then table.insert(recent, t) end
    end
    teleTimes = recent
    if #recent >= 6 then return false, 60 - (now - recent[1]) end
    local last = recent[#recent]
    if last and now - last < 8 then return false, 8 - (now - last) end
    return true
end

local function safeTeleport(placeId, jobId)
    if teleporting then return false end
    local okNow, wait = teleportAllowed()
    if not okNow then
        setStatus(string.format("Esperando %.0fs para trocar (proteção)", wait))
        task.wait(wait)
    end
    table.insert(teleTimes, os.clock())
    teleporting, teleFailed = true, false
    setPhase("teleport", jobId)
    queueSelf(true)
    task.wait(0.5)
    local ok = pcall(function() TeleportService:TeleportToPlaceInstance(placeId, jobId, player) end)
    if not ok then
        teleporting = false
        setPhase("ready")
        return false
    end
    local t0 = os.clock()
    while teleporting and not teleFailed and os.clock() - t0 < 25 do task.wait(0.5) end
    teleporting = false
    if teleFailed then setPhase("ready") end
    return not teleFailed
end

step()
----------------------------------------------------------------
-- TROCAR DE SERVIDOR (servidores publicos que ainda nao visitou)
----------------------------------------------------------------
local pickFails = 0
local function pickServer()
    local seen = {}
    for _, id in ipairs(S.visited) do seen[id] = true end
    local cursor, options = nil, {}
    for _ = 1, 5 do
        local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&limit=100%s",
            game.PlaceId, math.random() < 0.5 and "Asc" or "Desc", cursor and ("&cursor=" .. cursor) or "")
        local ok, body = pcall(function() return game:HttpGet(url) end)
        if not ok then
            -- PROTECAO 8: a lista falhou (limite do Roblox): espera mais na proxima
            pickFails = (pickFails or 0) + 1
            task.wait(math.min(30, 3 * pickFails))
            break
        end
        pickFails = 0
        local ok2, data = pcall(function() return Http:JSONDecode(body) end)
        if not ok2 or type(data) ~= "table" or type(data.data) ~= "table" then break end
        for _, sv in ipairs(data.data) do
            if sv.id ~= game.JobId and not seen[sv.id]
                and (tonumber(sv.playing) or 0) <= (tonumber(sv.maxPlayers) or 0) - S.minFree then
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
            if S.hopDelay > 0 then task.wait(S.hopDelay) end
            setStatus("Trocando para " .. id:sub(1, 8) .. "...")
            if not safeTeleport(game.PlaceId, id) then
                task.wait(3) -- falhou (cheio/fechado): tenta outro
            end
        end
        if not S.hunting and not manual then break end
    end
    hopping = false
end

step()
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
            if (weather and elapsed >= S.settle) or elapsed >= S.waitTime then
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

step()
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
gui:SetAttribute("jobId", game.JobId)
gui:SetAttribute("startedAt", os.clock())
gui:SetAttribute("version", VERSION)
do
    local pg = player:WaitForChild("PlayerGui")
    local old = pg:FindFirstChild("RXWeather")
    if old then old:Destroy() end
    gui.Parent = pg
end

local win = Instance.new("Frame")
win.Size = UDim2.fromOffset(300, 460)
win.Position = (S.winX >= 0) and UDim2.fromOffset(S.winX, S.winY) or UDim2.new(0.5, -150, 0, 70)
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

step()
-- painel: so titulos
-- numero com botoes - e + (e da para digitar no meio)
local function num(title, key, lo, hi, stepBy)
    stepBy = stepBy or 1
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, -6, 0, 30)
    row.BackgroundColor3 = C.item
    row.LayoutOrder = nextOrder()
    row.Parent = body
    corner(row, 7)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, -112, 1, 0)
    l.Position = UDim2.fromOffset(10, 0)
    l.BackgroundTransparency = 1
    l.Text = title
    l.TextColor3 = C.text
    l.Font = Enum.Font.GothamMedium
    l.TextSize = 11
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.TextTruncate = Enum.TextTruncate.AtEnd
    l.Parent = row
    local box = Instance.new("TextBox")
    box.Size = UDim2.fromOffset(40, 22)
    box.Position = UDim2.new(1, -76, 0.5, -11)
    box.BackgroundColor3 = C.bg
    box.Text = tostring(S[key])
    box.TextColor3 = C.text
    box.Font = Enum.Font.GothamBold
    box.TextSize = 11
    box.ClearTextOnFocus = false
    box.Parent = row
    corner(box, 6)
    local function set(n)
        n = math.floor(n * 100 + 0.5) / 100 -- sem limite: aceita qualquer numero
        S[key] = n
        box.Text = tostring(n)
        saveNow()
    end
    local function small(text, x, delta)
        local b = Instance.new("TextButton")
        b.Size = UDim2.fromOffset(24, 22)
        b.Position = UDim2.new(1, x, 0.5, -11)
        b.BackgroundColor3 = C.hover
        b.Text = text
        b.TextColor3 = C.text
        b.Font = Enum.Font.GothamBold
        b.TextSize = 14
        b.Parent = row
        corner(b, 6)
        connect(b.MouseButton1Click, function() set((tonumber(S[key]) or lo) + delta) end)
    end
    small("-", -104, -stepBy)
    small("+", -32, stepBy)
    connect(box.FocusLost, function()
        local n = tonumber(box.Text)
        if n then set(n) else box.Text = tostring(S[key]) end
    end)
end
local function flag(title, key, after)
    return toggle(title, S[key], function(v)
        S[key] = v
        saveNow()
        if after then after(v) end
    end)
end

UI.status = info("Clima aqui: ...", C.text)

section("PROCURA")
input("Clima procurado", S.target, function(t, box)
    if t ~= "" then S.target = t end
    box.Text = S.target
    save()
end)
UI.huntToggle = flag("Procurar", "hunting", function(v)
    if v then task.spawn(hunt) end
end)
flag("Continuar depois de achar", "keepGoing")
num("Esperar o clima no máximo (s)", "waitTime", 3, 120, 1)
num("Esperar depois do clima (s)", "settle", 0, 30, 0.5)
num("Pausa antes de trocar (s)", "hopDelay", 0, 60, 1)
num("Vagas livres mínimas", "minFree", 1, 20, 1)
button("TROCAR DE SERVIDOR", nil, function() hop(true) end)
button("LIMPAR VISITADOS", C.danger, function()
    S.visited, S.history = {}, {}
    save()
end)

section("EXECUTAR DE NOVO")
flag("Executar ao entrar em outro servidor", "autoExec")
flag("Usar fila do executor", "useQueue")
num("Esperar para executar (s)", "execDelay", 5, 120, 5)

section("DISCORD")
flag("Avisar quando achar", "onFound")
flag("Avisar cada servidor", "onEach")
flag("Marcar @everyone", "mention")
button("TESTAR WEBHOOK", C.accent, function()
    if sendWebhook("Teste", 0xFEE75C, readWeather()) then setStatus("Webhook enviado") end
end)

section("ENTRAR")
local joinBox = input("JobId ou link", S.joinText, function(t)
    S.joinText = t
    save()
end)
joinBox.PlaceholderText = "cole aqui"
button("ENTRAR", C.on, function() joinServer(joinBox.Text) end)
function UI.refresh() end

step()
-- botao do topo: X fecha (2 cliques)
local function unload()
    if unloaded then return end
    saveNow()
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

-- arrastar a janela pelo topo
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
-- guarda onde voce deixou a janela
connect(win:GetPropertyChangedSignal("AbsolutePosition"), function()
    S.winX, S.winY = math.floor(win.AbsolutePosition.X), math.floor(win.AbsolutePosition.Y)
    save()
end)

----------------------------------------------------------------
-- LOOP DO PAINEL + CONTINUA A PROCURA DEPOIS DO TELEPORTE
----------------------------------------------------------------
UI.msg = "Pronto"
task.spawn(function()
    task.wait(3)
    while not unloaded do
        pcall(function()
            local extra = ""
            if SAFE then extra = extra .. "\nMODO SEGURO (crash anterior)" .. (S.useQueue and "" or " - fila desligada") end
            if UI.newVersion then extra = extra .. "\nVersão " .. UI.newVersion .. " no GitHub: entra no próximo servidor" end
            UI.status.Text = "Clima aqui: " .. (readWeather() or "?") .. "\n" .. tostring(UI.msg) .. extra
        end)
        task.wait(1)
    end
end)

if S.hunting then
    task.delay(3, hunt)
end

-- copia do script no PC (o proximo servidor carrega dela, sem internet)
task.delay(SAFE and 60 or 20, function()
    if unloaded or not writefile then return end
    local ok, src = pcall(function() return game:HttpGet(SCRIPT_URL .. "?t=" .. tostring(tick())) end)
    if ok and type(src) == "string" and src:find("RX WEATHER", 1, true) then
        pcall(writefile, CACHE, src)
        -- PROTECAO 5: versao nova no GitHub NAO roda por cima desta (podia crashar);
        -- ela entra sozinha no proximo servidor (a fila sempre baixa a mais nova)
        local remote = src:match('local VERSION = "([^"]+)"')
        if remote and remote ~= VERSION then
            UI.newVersion = remote
        end
    end
end)

-- PROTECAO 6: 10s rodando sem problema = carregamento ok (zera o contador de crash)
task.delay(10, function()
    if unloaded then return end
    crashes = 0
    setPhase("ready")
    pcall(function()
        local g = getgenv and getgenv()
        if g then g.RXW_LOADING = nil end
    end)
end)

-- prepara a execucao no proximo servidor (qualquer troca: procura, portal, entrar)
task.delay(20, function()
    if not unloaded then queueSelf() end
end)

log(VERSION .. " carregado")
