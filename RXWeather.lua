-- RX WEATHER - procura servidor com clima (ex.: Aurora) e avisa no Discord.
-- Jogo: Above | Executor: Xeno
-- Rodar sozinho em todo servidor: coloque o loadstring em %localappdata%\Xeno\autoexec

----------------------------------------------------------------
-- LINKS FIXOS (so mudam aqui no codigo; o painel nao edita)
----------------------------------------------------------------
local WEBHOOK_URL = "https://discord.com/api/webhooks/1583530181665103993/HNW7wjv6xg1985ldBQTHLqJL5ESg3RVORx5JjrjoqEKTgHukUI53kvzeQ0Jt8QgExkfV"
local VERSION = "v3.8"

----------------------------------------------------------------
-- INICIO RAPIDO: so espera o basico do jogo existir
----------------------------------------------------------------
if not game:IsLoaded() then
    game.Loaded:Wait()
end
local Players = game:GetService("Players")
local player = Players.LocalPlayer
while not player do
    task.wait()
    player = Players.LocalPlayer
end
local playerGui = player:WaitForChild("PlayerGui", 30)
if not playerGui then return end

-- contas que NAO carregam o script: so descarregam o que estiver aberto
local BLOCKED = {reflex_r7 = true}
if BLOCKED[player.Name:lower()] then
    pcall(function()
        local g = getgenv and getgenv()
        if g and g.RXW_Unload then g.RXW_Unload() end
    end)
    pcall(function()
        local old = playerGui:FindFirstChild("RXWeather")
        if old then old:Destroy() end
    end)
    pcall(function() game:GetService("RunService"):Set3dRenderingEnabled(true) end)
    return
end

-- uma copia por servidor: se ja tem a janela desta versao aberta aqui, nao abre outra
do
    local old = playerGui:FindFirstChild("RXWeather")
    if old and old:GetAttribute("jobId") == game.JobId and old:GetAttribute("version") == VERSION then
        return
    end
end

local genv = {}
pcall(function() if getgenv then genv = getgenv() end end)
if genv.RXW_Unload then pcall(genv.RXW_Unload) end

local Http = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local UIS = game:GetService("UserInputService")

----------------------------------------------------------------
-- CONFIGURACOES SALVAS (RXWeather.json na pasta workspace do Xeno)
----------------------------------------------------------------
local FILE = "RXWeather.json"
local S = {
    target = "Aurora",   -- clima procurado
    hunting = false,     -- procurando
    keepGoing = false,   -- continua trocando depois de achar
    waitTime = 10,       -- tempo maximo esperando o clima aparecer (s)
    settle = 2,          -- depois que o clima aparece, espera isso antes de decidir (s)
    hopDelay = 0,        -- pausa antes de cada troca (s)
    minFree = 2,         -- vagas livres minimas no servidor escolhido
    parallel = 2,        -- pedidos de lista de servidores ao mesmo tempo (a API limita: 2 e o seguro)
    hopGap = 3,          -- intervalo minimo entre trocas (s)
    expireMin = 30,      -- apaga servidores do cache depois de X minutos (0 = nunca)
    onlyTarget = false,  -- lista mostra so servidores com o clima procurado
    noRender = true,     -- nao desenha o mundo 3D (maximo de FPS; a interface continua)
    fpsCap = 0,          -- limite de FPS (0 = sem limite)
    onFound = true,      -- Discord quando achar
    onEach = false,      -- Discord de cada servidor checado
    mention = false,     -- @everyone
    winX = -1, winY = -1,
    conOpen = true, conX = -1, conY = -1,
    joinText = "",
    savedAt = 0,
    parFix = false,
    servers = {},        -- cache: [JobId] = {w = clima, t = os.time(), hit = bool, note = texto, p = jogadores}
    tomb = {},           -- servidores removidos do cache por voce: [JobId] = quando (vale para a equipe)
    clearedAt = 0,       -- "apagar tudo": tudo checado antes disso some para a equipe
}

local function load(tbl)
    if type(tbl) ~= "table" then return end
    for k, v in pairs(tbl) do
        if S[k] ~= nil and type(v) == type(S[k]) then S[k] = v end
    end
end
pcall(function()
    local ok, raw = pcall(readfile, FILE)
    if ok and type(raw) == "string" and raw ~= "" then
        local d = Http:JSONDecode(raw)
        load(d)
        -- versoes antigas: visited/history/found viram o cache novo
        if type(d.found) == "table" then
            for _, f in ipairs(d.found) do
                if f.job then S.servers[f.job] = {w = tostring(f.weather or "?"), t = os.time(), hit = true, note = ""} end
            end
        end
    end
end)
-- backup na memoria do Xeno (se o arquivo falhar)
pcall(function()
    local mem = genv.RXW_SETTINGS
    if type(mem) == "table" and (tonumber(mem.savedAt) or 0) > (tonumber(S.savedAt) or 0) then load(mem) end
end)


local function save()
    S.savedAt = os.time()
    pcall(function()
        local copy = {}
        for k, v in pairs(S) do copy[k] = v end
        genv.RXW_SETTINGS = copy
    end)
    if writefile then pcall(function() writefile(FILE, Http:JSONEncode(S)) end) end
end

local unloaded = false
local connections = {}
local function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(connections, c)
    return c
end

local UI = {msg = "Pronto"}

-- MAXIMO DE FPS: para de desenhar o mundo 3D (a tela fica preta, mas a interface e o
-- clima do topo continuam) e baixa a qualidade grafica
local RunService = game:GetService("RunService")
local function applyRender()
    pcall(function() RunService:Set3dRenderingEnabled(not S.noRender) end)
    if S.noRender then
        pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
    end
    local cap = (tonumber(S.fpsCap) or 0) > 0 and S.fpsCap or 1000
    pcall(function() if setfpscap then setfpscap(cap) end end)
end
applyRender()
-- CONSOLE: tudo que acontece vai para a janela "RX CONSOLE" (ultimas 300 linhas)
local LOGS = {}
local function clog(kind, text)
    local line = os.date("%H:%M:%S") .. "  [" .. kind .. "]  " .. tostring(text):gsub("[\r\n]+", " ")
    table.insert(LOGS, line)
    if #LOGS > 300 then table.remove(LOGS, 1) end
    if UI.pushLog then pcall(UI.pushLog, line, kind) end
end

local function setStatus(text)
    if UI.msg ~= text then clog("STATUS", text) end
    UI.msg = text
end

----------------------------------------------------------------
-- CACHE DE SERVIDORES
----------------------------------------------------------------
local function expired(rec)
    return S.expireMin > 0 and os.time() - (tonumber(rec.t) or 0) > S.expireMin * 60
end

local function cleanCache()
    local n = 0
    for job, t in pairs(S.tomb) do
        if os.time() - (tonumber(t) or 0) > 86400 then S.tomb[job] = nil end
    end
    for job, rec in pairs(S.servers) do
        if type(rec) ~= "table" or expired(rec) then
            S.servers[job] = nil
            n += 1
        end
    end
    return n
end

----------------------------------------------------------------
-- EQUIPE: varias contas (varios Roblox) trabalhando juntas
-- Cada conta grava RXTeam_<id>.json na pasta workspace do Xeno (o mesmo para todas):
-- servidor atual, para qual servidor esta indo, estado e o cache dela.
-- Todas leem os arquivos das outras: ninguem entra no servidor de outra conta,
-- nem no que outra esta indo, nem no que esta no cache de qualquer uma.
-- So UMA conta (a lider) pede a lista de servidores; as outras usam a reserva dela.
----------------------------------------------------------------
local Team = {me = tostring(player.UserId), members = {}, claim = "", claimAt = 0,
    state = "parado", weather = "?"}
local TEAM_PREFIX, TEAM_INDEX = "RXTeam_", "RXTeam_index.json"
local ALIVE = 20 -- segundos sem sinal = conta parada

local function readJson(path)
    local ok, raw = pcall(readfile, path)
    if not ok or type(raw) ~= "string" or raw == "" then return nil end
    local ok2, d = pcall(function() return Http:JSONDecode(raw) end)
    return ok2 and d or nil
end

function Team.ids()
    local ids = {[Team.me] = true}
    pcall(function()
        for _, p in ipairs(listfiles("")) do
            local id = tostring(p):match(TEAM_PREFIX .. "(%d+)%.json")
            if id then ids[id] = true end
        end
    end)
    local idx = readJson(TEAM_INDEX)
    local changed = type(idx) ~= "table"
    idx = type(idx) == "table" and idx or {}
    for _, id in ipairs(idx) do ids[tostring(id)] = true end
    if not table.find(idx, Team.me) then
        table.insert(idx, Team.me)
        changed = true
    end
    if changed and writefile then pcall(writefile, TEAM_INDEX, Http:JSONEncode(idx)) end
    return ids
end

function Team.write()
    if not writefile then return end
    local data = {uid = Team.me, name = player.Name, job = game.JobId, claim = Team.claim,
        claimAt = Team.claimAt, state = Team.state, weather = Team.weather, at = os.time(),
        servers = S.servers, tomb = S.tomb, clearedAt = S.clearedAt, version = VERSION}
    pcall(function() writefile(TEAM_PREFIX .. Team.me .. ".json", Http:JSONEncode(data)) end)
end

function Team.read()
    local members = {}
    for id in pairs(Team.ids()) do
        if id ~= Team.me then
            local d = readJson(TEAM_PREFIX .. id .. ".json")
            if type(d) == "table" and os.time() - (tonumber(d.at) or 0) < 3600 then
                d.alive = os.time() - (tonumber(d.at) or 0) < ALIVE
                members[id] = d
            end
        end
    end
    Team.members = members
end

-- lider = conta ativa com o menor id (ela e quem pede a lista de servidores)
function Team.leader()
    local best = Team.me
    for id, d in pairs(Team.members) do
        if d.alive and tonumber(id) < tonumber(best) then best = id end
    end
    return best
end
function Team.isLeader() return Team.leader() == Team.me end

-- outra conta esta neste servidor ou indo para ele?
function Team.busy(job)
    for _, d in pairs(Team.members) do
        if d.alive then
            if d.job == job then return true, d.name end
            if d.claim == job and os.time() - (tonumber(d.claimAt) or 0) < 45 then return true, d.name end
        end
    end
    return false
end

local function clearedAtAll()
    local c = tonumber(S.clearedAt) or 0
    for _, d in pairs(Team.members) do c = math.max(c, tonumber(d.clearedAt) or 0) end
    return c
end
local function tombAt(job)
    local t = tonumber(S.tomb[job]) or 0
    for _, d in pairs(Team.members) do
        if type(d.tomb) == "table" then t = math.max(t, tonumber(d.tomb[job]) or 0) end
    end
    return t
end

-- cache de TODA a equipe: [JobId] = {rec = registro, by = nome da conta}
function Team.union()
    local out, cleared = {}, clearedAtAll()
    local function add(job, rec, by)
        if type(rec) ~= "table" or expired(rec) then return end
        local t = tonumber(rec.t) or 0
        if t <= cleared or t <= tombAt(job) then return end
        local cur = out[job]
        if not cur or t > (tonumber(cur.rec.t) or 0) then out[job] = {rec = rec, by = by} end
    end
    for job, rec in pairs(S.servers) do add(job, rec, player.Name) end
    for _, d in pairs(Team.members) do
        if type(d.servers) == "table" then
            for job, rec in pairs(d.servers) do add(job, rec, d.name or "?") end
        end
    end
    return out
end

local unionCache, unionAt = {}, 0
function Team.known(job)
    if os.clock() - unionAt > 1 then
        unionCache, unionAt = Team.union(), os.clock()
    end
    return unionCache[job] ~= nil
end

function Team.remove(job)
    S.servers[job] = nil
    S.tomb[job] = os.time()
    unionAt = 0
    save()
    Team.write()
end
function Team.clearAll()
    S.servers = {}
    S.clearedAt = os.time()
    unionAt = 0
    save()
    Team.write()
end


local function remember(job, weather, hit)
    S.servers[job] = {w = tostring(weather or "?"), t = os.time(), hit = hit and true or false,
        note = (S.servers[job] and S.servers[job].note) or "", p = #Players:GetPlayers()}
    save()
    unionAt = 0
    Team.write()
    if UI.refreshList then pcall(UI.refreshList) end
end


local function agoText(t)
    local d = os.time() - (tonumber(t) or 0)
    if d < 60 then return d .. "s" end
    if d < 3600 then return math.floor(d / 60) .. " min" end
    return math.floor(d / 3600) .. " h"
end

----------------------------------------------------------------
-- CLIMA: texto no topo da tela do jogo
----------------------------------------------------------------
local function readWeather()
    local strip = playerGui:FindFirstChild("AboveTopStrip")
    local stats = strip and strip:FindFirstChild("Stats")
    if not stats then return nil end
    for _, f in ipairs(stats:GetChildren()) do
        local lbl = f:FindFirstChild("Weather")
        if lbl and lbl:IsA("TextLabel") and lbl.Text ~= "" then return lbl.Text end
    end
    return nil
end

local function isTarget(w)
    return w ~= nil and S.target ~= "" and w:lower():find(S.target:lower(), 1, true) ~= nil
end

----------------------------------------------------------------
-- DISCORD
----------------------------------------------------------------
local function requestFn()
    return (syn and syn.request) or http_request or request or (http and http.request) or (fluxus and fluxus.request)
end

local function joinCode(placeId, jobId)
    return string.format('game:GetService("TeleportService"):TeleportToPlaceInstance(%d,\'%s\')',
        placeId or game.PlaceId, jobId or game.JobId)
end

local function browserLink(placeId, jobId)
    return string.format(
        "https://play.roblox.com/games/start?placeId=%d&gameInstanceId=%s&joinAttemptId=%s&showedMaturityRating=true",
        placeId or game.PlaceId, jobId or game.JobId, Http:GenerateGUID(false):lower())
end

local function sendWebhook(title, color, weather)
    if not WEBHOOK_URL:match("^https://[%w%.]*discord[%w%.]*%.com/api/webhooks/") then
        setStatus("Webhook sem link no script")
        return false
    end
    local req = requestFn()
    if not req then
        setStatus("O executor não tem request()")
        return false
    end
    local job = game.JobId
    -- nome da conta bem destacado: no texto da mensagem, no topo do card e no primeiro campo
    local who = player.DisplayName ~= player.Name
        and (player.DisplayName .. " (@" .. player.Name .. ")") or player.Name
    local body = {
        content = (S.mention and "@everyone " or "") .. "**👤 " .. who .. "** — " .. title,
        embeds = {{
            author = {name = "👤 Conta: " .. who,
                url = "https://www.roblox.com/users/" .. player.UserId .. "/profile"},
            title = title,
            color = color,
            fields = {
                {name = "👤 Conta que achou", value = "**" .. who .. "**"},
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
    local ok, res = pcall(req, {Url = WEBHOOK_URL, Method = "POST",
        Headers = {["Content-Type"] = "application/json"}, Body = Http:JSONEncode(body)})
    local code = ok and type(res) == "table" and (res.StatusCode or res.Status) or nil
    if ok and (not code or (tonumber(code) and tonumber(code) < 300)) then
        clog("DISCORD", "enviado: " .. title)
        return true
    end
    clog("DISCORD", "falhou: " .. tostring(code or res))
    setStatus("Webhook falhou: " .. tostring(code or res))
    return false
end

----------------------------------------------------------------
-- TELEPORTE (um por vez, com limite de frequencia)
----------------------------------------------------------------
local teleporting, teleFailed, teleStarted = false, false, false
local teleTimes = {}
connect(TeleportService.TeleportInitFailed, function(plr, result, msg)
    if plr == player then
        teleporting, teleFailed = false, true
        clog("TELEPORTE", "falhou: " .. tostring(result) .. " - " .. tostring(msg))
        setStatus("Não entrou: " .. tostring(result))
    end
end)
connect(player.OnTeleport, function(state)
    clog("TELEPORTE", "estado: " .. tostring(state))
    if state == Enum.TeleportState.Started or state == Enum.TeleportState.InProgress then
        teleStarted = true
    elseif state == Enum.TeleportState.Failed then
        teleporting, teleFailed = false, true
    end
end)

local function safeTeleport(placeId, jobId)
    if teleporting then return false end
    -- no maximo 1 a cada 8s e 6 por minuto (o Roblox limita)
    local now, recent = os.clock(), {}
    for _, t in ipairs(teleTimes) do if now - t < 60 then table.insert(recent, t) end end
    teleTimes = recent
    local waitFor = 0
    if #recent >= 12 then waitFor = 60 - (now - recent[1]) end
    local gap = math.max(0, tonumber(S.hopGap) or 3)
    if recent[#recent] and now - recent[#recent] < gap then waitFor = math.max(waitFor, gap - (now - recent[#recent])) end
    if waitFor > 0 then
        setStatus(string.format("Esperando %.0fs para trocar (limite do Roblox)", waitFor))
        task.wait(waitFor)
    end
    table.insert(teleTimes, os.clock())
    teleporting, teleFailed, teleStarted = true, false, false
    clog("TELEPORTE", "tentando " .. jobId)
    local ok, err = pcall(function() TeleportService:TeleportToPlaceInstance(placeId, jobId, player) end)
    if not ok then
        teleporting = false
        clog("TELEPORTE", "erro ao pedir: " .. tostring(err))
        return false
    end
    -- se em 8s nem comecou, conta como falha e tenta outro (antes esperava 25s)
    local t0 = os.clock()
    while teleporting and not teleFailed do
        local limit = teleStarted and 25 or 8
        if os.clock() - t0 > limit then
            clog("TELEPORTE", "sem resposta em " .. limit .. "s, tentando outro")
            teleFailed = true
            break
        end
        task.wait(0.2)
    end
    teleporting = false
    return not teleFailed
end

local UUID = "%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x"
local function joinServer(text)
    text = text or ""
    local job = text:match("gameInstanceId=(" .. UUID .. ")")
    if not job and not text:find("joinAttemptId", 1, true) then job = text:match(UUID) end
    local place = tonumber(text:match("TeleportToPlaceInstance%(%s*(%d+)") or text:match("placeId=(%d+)") or "") or game.PlaceId
    if not job then setStatus("Não achei o JobId nesse texto") return end
    if job == game.JobId then setStatus("Você já está nesse servidor") return end
    setStatus("Entrando em " .. job:sub(1, 8) .. "...")
    task.spawn(function()
        if not safeTeleport(place, job) then setStatus("Não deu para entrar nesse servidor") end
    end)
end

----------------------------------------------------------------
-- TROCAR DE SERVIDOR (pula os que estao no cache)
----------------------------------------------------------------
-- RESERVA DE SERVIDORES: varios pedidos da lista ao mesmo tempo (paginas diferentes),
-- e o resultado fica guardado para a proxima troca ser instantanea
-- ===== VARREDURA DE SERVIDORES =====
-- Percorre a lista INTEIRA de servidores publicos (pagina por pagina, 100 por pedido),
-- no ritmo maximo que a API deixa: acelera enquanto da certo e freia quando ela limita.
-- Cada servidor guarda quantos jogadores tem; so entra em quem tem vaga.
local pool = {}          -- [JobId] = {t = quando viu (unix), playing, max}
local tried = {}         -- servidores que ja tentou entrar nesta sessao

-- relogio em segundos com fracao, igual em todos os servidores (os.clock nao serve entre servidores)
local function now()
    return DateTime.now().UnixTimestampMillis / 1000
end

-- O limite da API e por PC/conta e continua valendo quando voce troca de servidor.
-- Por isso o ritmo aprendido, a pausa e a reserva ficam SALVOS e passam de um servidor
-- para o outro: o servidor novo nao sai pedindo lista (que era o que estourava o limite).
local POOL_FILE = "RXWeather_pool.json"
local crawl = {
    interval = 4,        -- segundos entre pedidos (aprende sozinho)
    cursor = nil, sort = "Asc",
    pages = 0,
    lastReq = 0,         -- quando fez o ultimo pedido (unix)
    cooldownUntil = 0,   -- pausa por limite ate (unix)
    strikes = 0,         -- limites seguidos
    okStreak = 0,        -- pedidos certos seguidos
}
local MIN_INTERVAL, MAX_INTERVAL = 1.5, 30

pcall(function()
    local ok, raw = pcall(readfile, POOL_FILE)
    if not ok or type(raw) ~= "string" or raw == "" then return end
    local d = Http:JSONDecode(raw)
    if type(d) ~= "table" then return end
    for k in pairs(crawl) do
        if d[k] ~= nil and type(d[k]) == type(crawl[k]) then crawl[k] = d[k] end
    end
    if type(d.cursor) == "string" then crawl.cursor = d.cursor end
    if type(d.pool) == "table" then
        local t = now()
        for id, sv in pairs(d.pool) do
            if type(sv) == "table" and t - (tonumber(sv.t) or 0) < 600 then
                pool[id] = {t = tonumber(sv.t) or 0, playing = tonumber(sv.p) or 0, max = tonumber(sv.m) or 0}
            end
        end
    end
end)
crawl.interval = math.clamp(tonumber(crawl.interval) or 4, MIN_INTERVAL, MAX_INTERVAL)

local poolSaveQueued = false
local function savePool()
    if poolSaveQueued or not writefile or not Team.isLeader() then return end
    poolSaveQueued = true
    task.delay(1, function()
        poolSaveQueued = false
        local out, n = {}, 0
        for id, sv in pairs(pool) do
            n += 1
            if n > 1500 then break end
            out[id] = {t = sv.t, p = sv.playing, m = sv.max}
        end
        pcall(function()
            writefile(POOL_FILE, Http:JSONEncode({
                pool = out, cursor = crawl.cursor or "", sort = crawl.sort, interval = crawl.interval,
                lastReq = crawl.lastReq, cooldownUntil = crawl.cooldownUntil, strikes = crawl.strikes,
            }))
        end)
    end)
end

-- baixa um link: HttpGet do jogo; se falhar, pelo request() do executor
local function httpGet(url)
    local ok, body = pcall(function() return game:HttpGet(url) end)
    if ok and type(body) == "string" and body ~= "" then return body end
    local req = (syn and syn.request) or http_request or request or (http and http.request)
    if req then
        local ok2, res = pcall(req, {Url = url, Method = "GET"})
        if ok2 and type(res) == "table" and type(res.Body) == "string" then return res.Body end
    end
    return nil, tostring(body)
end

local function poolStats()
    local total, free, t = 0, 0, now()
    for id, sv in pairs(pool) do
        if t - sv.t > 600 then
            pool[id] = nil -- mais de 10 min: a lotacao ja mudou
        else
            total += 1
            if sv.max <= 0 or sv.playing < sv.max then free += 1 end
        end
    end
    return total, free
end

-- um pedido: true (ok), false (limite da API) ou nil (erro de rede)
local function fetchNext()
    local url = string.format(
        "https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=%s&limit=100&excludeFullGames=true%s",
        game.PlaceId, crawl.sort, (crawl.cursor and crawl.cursor ~= "") and ("&cursor=" .. crawl.cursor) or "")
    crawl.lastReq = now()
    local body, err = httpGet(url)
    if not body then
        clog("LISTA", "falhou: " .. tostring(err))
        return nil
    end
    local ok2, data = pcall(function() return Http:JSONDecode(body) end)
    if not ok2 or type(data) ~= "table" or type(data.data) ~= "table" then
        return false
    end
    local t, free = now(), 0
    for _, sv in ipairs(data.data) do
        if type(sv.id) == "string" then
            local p, m = tonumber(sv.playing) or 0, tonumber(sv.maxPlayers) or 0
            pool[sv.id] = {t = t, playing = p, max = m}
            if m <= 0 or p < m then free += 1 end
        end
    end
    crawl.pages += 1
    if type(data.nextPageCursor) == "string" then
        crawl.cursor = data.nextPageCursor
    else
        clog("LISTA", string.format("lista completa lida (%d páginas)", crawl.pages))
        crawl.cursor, crawl.pages = nil, 0
        crawl.sort = crawl.sort == "Asc" and "Desc" or "Asc"
    end
    local total, freeAll = poolStats()
    clog("LISTA", string.format("pág. %d: %d servidores (%d com vaga)  •  reserva %d (%d com vaga)",
        crawl.pages, #data.data, free, total, freeAll))
    return true
end

-- so pede quando precisa: reserva com poucos servidores livres
local function wantMore()
    local _, free = poolStats()
    return free < 300
end

-- VARREDURA: respeita o ritmo aprendido e a pausa (mesmo vindo de outro servidor)
--  * deu certo 3x seguidas: diminui 5% o intervalo (vai achando o maximo)
--  * limite: aumenta 50% o intervalo e pausa 15s, 30s, 60s... (ate 2 min)
task.spawn(function()
    while not unloaded do
        local t = now()
        local nextAt = math.max(crawl.lastReq + crawl.interval, crawl.cooldownUntil)
        if not Team.isLeader() then
            -- nao e a lider: so le a reserva que a lider salva
            if t - (crawl.reloadAt or 0) > 4 then
                crawl.reloadAt = t
                local d = readJson(POOL_FILE)
                if type(d) == "table" and type(d.pool) == "table" then
                    for id, sv in pairs(d.pool) do
                        if type(sv) == "table" and not tried[id] and t - (tonumber(sv.t) or 0) < 600 then
                            pool[id] = {t = tonumber(sv.t) or 0, playing = tonumber(sv.p) or 0, max = tonumber(sv.m) or 0}
                        end
                    end
                end
            end
        elseif t >= nextAt and wantMore() then
            local r = fetchNext()
            if r == true then
                crawl.strikes = 0
                crawl.okStreak += 1
                if crawl.okStreak >= 3 then
                    crawl.okStreak = 0
                    crawl.interval = math.max(MIN_INTERVAL, crawl.interval * 0.95)
                end
            elseif r == false then
                crawl.okStreak = 0
                crawl.strikes += 1
                crawl.interval = math.min(MAX_INTERVAL, crawl.interval * 1.5)
                local pause = math.min(120, 15 * 2 ^ (crawl.strikes - 1))
                crawl.cooldownUntil = now() + pause
                clog("LISTA", string.format("API limitou: pausa %ds, ritmo agora %.1fs por pedido", pause, crawl.interval))
            end
            savePool()
        end
        task.wait(0.25)
    end
end)

-- melhor servidor da reserva: o que tem mais vagas (nunca o atual/cache/ja tentado)
local lastWhy = ""
local function bestFromPool()
    local best, bestFree, loose, looseFree
    local why = {cache = 0, tentado = 0, cheio = 0, poucasVagas = 0, equipe = 0}
    poolStats() -- limpa os velhos
    for id, sv in pairs(pool) do
        if id == game.JobId then
        elseif Team.known(id) then why.cache += 1
        elseif Team.busy(id) then why.equipe += 1
        elseif tried[id] then why.tentado += 1
        else
            local free = (sv.max > 0) and (sv.max - sv.playing) or 99
            if free <= 0 then
                why.cheio += 1
            elseif free >= S.minFree then
                if not bestFree or free > bestFree then best, bestFree = id, free end
            else
                why.poucasVagas += 1
                if not looseFree or free > looseFree then loose, looseFree = id, free end
            end
        end
    end
    lastWhy = string.format("descartados: cache %d, outra conta %d, já tentados %d, cheios %d, poucas vagas %d",
        why.cache, why.equipe, why.tentado, why.cheio, why.poucasVagas)
    return best or loose, (best and bestFree) or looseFree
end

local function pickServer()
    cleanCache()
    local t0 = os.clock()
    local id, free = bestFromPool()
    -- reserva vazia: espera a varredura trazer servidores (ate 30s)
    while not id and os.clock() - t0 < 30 and not unloaded do
        task.wait(0.5)
        id, free = bestFromPool()
    end
    local total, freeAll = poolStats()
    clog("RESERVA", string.format("escolhido: %s (%s vagas)  •  reserva %d (%d com vaga)  •  %s",
        tostring(id), tostring(free), total, freeAll, lastWhy))
    return id
end

local hopping = false
local function hop(manual)
    if hopping then return end
    hopping = true
    for attempt = 1, 10 do
        if unloaded then break end
        local id = pickServer()
        if not id then
            setStatus("Nenhum servidor novo livre (tentativa " .. attempt .. ")")
            task.wait(3)
        else
            if S.hopDelay > 0 then task.wait(S.hopDelay) end
            tried[id] = true
            pool[id] = nil
            savePool()
            Team.claim, Team.claimAt, Team.state = id, os.time(), "trocando"
            Team.write()
            setStatus("Trocando para " .. id:sub(1, 8) .. "...")
            if safeTeleport(game.PlaceId, id) then break end
            remember(id, "não entrou", false) -- nao tenta esse de novo agora
        end
        if not S.hunting and not manual then break end
    end
    hopping = false
end

----------------------------------------------------------------
-- PROCURA
----------------------------------------------------------------
local hunting = false
local function hunt()
    if hunting then return end
    hunting = true
    local t0 = os.clock()
    while S.hunting and not unloaded do
        local w = readWeather()
        Team.state, Team.weather = "procurando", w or "?"
        local elapsed = os.clock() - t0
        if isTarget(w) then
            clog("CLIMA", "ACHOU " .. w .. " em " .. game.JobId)
            Team.state = "ACHOU " .. w
            remember(game.JobId, w, true)
            setStatus("ACHOU " .. w .. "!")
            if S.onFound then task.spawn(sendWebhook, "🌌 " .. w .. " encontrado!", 0x57F287, w) end
            pcall(function()
                game:GetService("StarterGui"):SetCore("SendNotification",
                    {Title = "RX WEATHER", Text = w .. " neste servidor!", Duration = 15})
            end)
            if not S.keepGoing then
                S.hunting = false
                if UI.huntToggle then UI.huntToggle.set(false, true) end
                save()
                break
            end
            task.wait(4)
            hop(false)
            t0 = os.clock()
        elseif (w and elapsed >= S.settle) or elapsed >= S.waitTime then
            clog("CLIMA", "aqui: " .. tostring(w or "não apareceu") .. " -> trocando")
            remember(game.JobId, w or "?", false)
            if S.onEach then task.spawn(sendWebhook, "Servidor checado", 0x5865F2, w) end
            hop(false)
            t0 = os.clock()
        else
            setStatus(string.format("Procurando %s... (%.0fs)", S.target, math.max(0, S.waitTime - elapsed)))
        end
        task.wait(0.5)
    end
    hunting = false
end

----------------------------------------------------------------
-- TELA
----------------------------------------------------------------
local C = {
    bg = Color3.fromRGB(17, 19, 27), header = Color3.fromRGB(26, 29, 41),
    item = Color3.fromRGB(31, 35, 49), hover = Color3.fromRGB(44, 50, 68),
    accent = Color3.fromRGB(92, 140, 255), on = Color3.fromRGB(72, 199, 128),
    off = Color3.fromRGB(64, 70, 90), danger = Color3.fromRGB(205, 70, 80),
    text = Color3.fromRGB(236, 239, 247), sub = Color3.fromRGB(140, 150, 175),
    hit = Color3.fromRGB(36, 84, 58),
}
local function corner(o, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r or 8)
    c.Parent = o
end
local function label(parent, text, size, color, font)
    local l = Instance.new("TextLabel")
    l.BackgroundTransparency = 1
    l.Text = text
    l.TextColor3 = color or C.text
    l.Font = font or Enum.Font.GothamMedium
    l.TextSize = size or 11
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.TextWrapped = true
    l.Parent = parent
    return l
end

local gui = Instance.new("ScreenGui")
gui.Name = "RXWeather"
gui.ResetOnSpawn = false
gui.DisplayOrder = 50
gui:SetAttribute("jobId", game.JobId)
gui:SetAttribute("version", VERSION)
do
    local old = playerGui:FindFirstChild("RXWeather")
    if old then old:Destroy() end
end
gui.Parent = playerGui

local win = Instance.new("Frame")
win.Size = UDim2.fromOffset(340, 500)
win.Position = (S.winX >= 0) and UDim2.fromOffset(S.winX, S.winY) or UDim2.new(0.5, -170, 0, 60)
win.BackgroundColor3 = C.bg
win.Parent = gui
corner(win, 12)

local header = Instance.new("TextButton")
header.Size = UDim2.new(1, 0, 0, 40)
header.BackgroundColor3 = C.header
header.Text = ""
header.AutoButtonColor = false
header.Parent = win
corner(header, 12)
local title = label(header, "RX WEATHER  ·  " .. VERSION, 13, C.text, Enum.Font.GothamBlack)
title.Size = UDim2.new(1, -100, 1, 0)
title.Position = UDim2.fromOffset(12, 0)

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
local function place(o)
    order += 1
    o.LayoutOrder = order
    o.Parent = body
    return o
end

local function section(text, desc)
    local f = Instance.new("Frame")
    f.Size = UDim2.new(1, -6, 0, 0)
    f.AutomaticSize = Enum.AutomaticSize.Y
    f.BackgroundTransparency = 1
    local l = Instance.new("UIListLayout")
    l.Padding = UDim.new(0, 1)
    l.Parent = f
    local t = label(f, text, 12, C.accent, Enum.Font.GothamBold)
    t.Size = UDim2.new(1, 0, 0, 20)
    if desc then
        local d = label(f, desc, 10, C.sub, Enum.Font.Gotham)
        d.Size = UDim2.new(1, 0, 0, 0)
        d.AutomaticSize = Enum.AutomaticSize.Y
    end
    place(f)
end

-- linha com titulo + descricao pequena embaixo; devolve a linha para por controles a direita
local function row(text, desc, rightWidth)
    local r = Instance.new("Frame")
    r.Size = UDim2.new(1, -6, 0, desc and 42 or 32)
    r.BackgroundColor3 = C.item
    corner(r, 7)
    local t = label(r, text, 11, C.text, Enum.Font.GothamMedium)
    t.Size = UDim2.new(1, -(rightWidth + 16), 0, 16)
    t.Position = UDim2.fromOffset(10, desc and 5 or 8)
    t.TextTruncate = Enum.TextTruncate.AtEnd
    if desc then
        local d = label(r, desc, 9, C.sub, Enum.Font.Gotham)
        d.Size = UDim2.new(1, -(rightWidth + 16), 0, 16)
        d.Position = UDim2.fromOffset(10, 22)
        d.TextTruncate = Enum.TextTruncate.AtEnd
    end
    place(r)
    return r
end

local function toggle(text, desc, key, after)
    local r = row(text, desc, 46)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 1, 0)
    btn.BackgroundTransparency = 1
    btn.Text = ""
    btn.Parent = r
    local track = Instance.new("Frame")
    track.Size = UDim2.fromOffset(36, 18)
    track.Position = UDim2.new(1, -46, 0.5, -9)
    track.Parent = r
    corner(track, 9)
    local knob = Instance.new("Frame")
    knob.Size = UDim2.fromOffset(14, 14)
    knob.BackgroundColor3 = Color3.new(1, 1, 1)
    knob.Parent = track
    corner(knob, 7)
    local ctl = {}
    local function render()
        track.BackgroundColor3 = S[key] and C.on or C.off
        knob.Position = S[key] and UDim2.new(1, -16, 0.5, -7) or UDim2.new(0, 2, 0.5, -7)
    end
    function ctl.set(v, silent)
        S[key] = v
        render()
        save()
        if not silent and after then after(v) end
    end
    connect(btn.MouseButton1Click, function() ctl.set(not S[key]) end)
    render()
    return ctl
end

local function smallButton(parent, text, color, w, x, fn)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(w, 22)
    b.Position = UDim2.new(1, x, 0.5, -11)
    b.BackgroundColor3 = color or C.hover
    b.Text = text
    b.TextColor3 = C.text
    b.Font = Enum.Font.GothamBold
    b.TextSize = 11
    b.Parent = parent
    corner(b, 6)
    connect(b.MouseButton1Click, function() task.spawn(fn) end)
    return b
end

-- numero sem limite, com - e +
local function num(text, desc, key, stepBy, after)
    local r = row(text, desc, 104)
    local box = Instance.new("TextBox")
    box.Size = UDim2.fromOffset(42, 22)
    box.Position = UDim2.new(1, -76, 0.5, -11)
    box.BackgroundColor3 = C.bg
    box.Text = tostring(S[key])
    box.TextColor3 = C.text
    box.Font = Enum.Font.GothamBold
    box.TextSize = 11
    box.ClearTextOnFocus = false
    box.Parent = r
    corner(box, 6)
    local function set(n)
        S[key] = math.floor(n * 100 + 0.5) / 100
        box.Text = tostring(S[key])
        save()
        if after then after() end
    end
    smallButton(r, "-", nil, 24, -104, function() set((tonumber(S[key]) or 0) - stepBy) end)
    smallButton(r, "+", nil, 24, -32, function() set((tonumber(S[key]) or 0) + stepBy) end)
    connect(box.FocusLost, function()
        local n = tonumber(box.Text)
        if n then set(n) else box.Text = tostring(S[key]) end
    end)
end

local function textInput(text, desc, value, width, onDone)
    local r = row(text, desc, width + 8)
    local box = Instance.new("TextBox")
    box.Size = UDim2.fromOffset(width, 22)
    box.Position = UDim2.new(1, -(width + 6), 0.5, -11)
    box.BackgroundColor3 = C.bg
    box.Text = value
    box.TextColor3 = C.text
    box.Font = Enum.Font.GothamBold
    box.TextSize = 11
    box.ClearTextOnFocus = false
    box.Parent = r
    corner(box, 6)
    connect(box.FocusLost, function() onDone(box.Text, box) end)
    return box
end

local function bigButton(text, color, fn)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -6, 0, 30)
    b.BackgroundColor3 = color or C.item
    b.Text = text
    b.TextColor3 = C.text
    b.Font = Enum.Font.GothamBold
    b.TextSize = 11
    corner(b, 7)
    place(b)
    connect(b.MouseButton1Click, function() task.spawn(fn) end)
    return b
end

----------------------------------------------------------------
-- CONTEUDO DO PAINEL
----------------------------------------------------------------
-- status
local statusBox = Instance.new("TextLabel")
statusBox.Size = UDim2.new(1, -6, 0, 0)
statusBox.AutomaticSize = Enum.AutomaticSize.Y
statusBox.BackgroundColor3 = C.item
statusBox.TextColor3 = C.text
statusBox.Font = Enum.Font.GothamMedium
statusBox.TextSize = 11
statusBox.TextWrapped = true
statusBox.TextXAlignment = Enum.TextXAlignment.Left
statusBox.Text = "..."
corner(statusBox, 7)
do
    local p = Instance.new("UIPadding")
    p.PaddingTop, p.PaddingBottom = UDim.new(0, 7), UDim.new(0, 7)
    p.PaddingLeft, p.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
    p.Parent = statusBox
end
place(statusBox)

section("PROCURA", "Troca de servidor sozinho até achar o clima. Lê o clima no topo da tela do jogo.")
textInput("Clima procurado", "Parte do nome já serve (ex.: Aurora)", S.target, 100, function(t, box)
    if t ~= "" then S.target = t end
    box.Text = S.target
    save()
end)
UI.huntToggle = toggle("Procurar", "Liga a troca automática de servidor", "hunting", function(v)
    if v then task.spawn(hunt) else setStatus("Procura desligada") end
end)
toggle("Continuar depois de achar", "Avisa e segue para o próximo servidor", "keepGoing")
num("Esperar o clima no máximo (s)", "Se o clima não aparecer, troca depois disso", "waitTime", 1)
num("Esperar depois do clima (s)", "Tempo para o texto do clima firmar", "settle", 0.5)
num("Pausa antes de trocar (s)", "Espera extra antes de cada troca", "hopDelay", 1)
num("Vagas livres mínimas", "Só entra em servidor com essas vagas", "minFree", 1)
num("Intervalo entre trocas (s)", "Menor = mais rápido (muito baixo o Roblox recusa)", "hopGap", 1)
bigButton("TROCAR DE SERVIDOR AGORA", nil, function() hop(true) end)

section("DESEMPENHO", "Para várias contas abertas: menos uso de PC e mais FPS.")
toggle("Não renderizar o mundo (máx FPS)", "Tela preta; interface e clima continuam funcionando", "noRender", applyRender)
num("Limite de FPS (0 = sem limite)", "Baixo (ex.: 15) economiza PC com várias contas", "fpsCap", 5, applyRender)

section("DISCORD", "O link do webhook fica fixo no script.")
toggle("Avisar quando achar", "Manda Join Server, clima, jogadores e link", "onFound")
toggle("Avisar cada servidor checado", "Uma mensagem por servidor visitado", "onEach")
toggle("Marcar @everyone", nil, "mention")
bigButton("TESTAR WEBHOOK", C.accent, function()
    if sendWebhook("Teste", 0xFEE75C, readWeather()) then setStatus("Webhook enviado") end
end)

section("ENTRAR EM SERVIDOR", "Cole o JobId, o código do Discord ou o link do navegador.")
local joinBox = textInput("JobId ou link", nil, S.joinText, 150, function(t)
    S.joinText = t
    save()
end)
joinBox.PlaceholderText = "cole aqui"
bigButton("ENTRAR", C.on, function() joinServer(joinBox.Text) end)

section("EQUIPE (CONTAS)",
    "Todas as contas com o RX WEATHER aberto. ★ = líder (pede a lista de servidores). Nenhuma entra no servidor de outra nem nos do cache.")
UI.teamLabel = label(body, "Só esta conta por enquanto", 11, C.text, Enum.Font.Code)
UI.teamLabel.Size = UDim2.new(1, -6, 0, 0)
UI.teamLabel.AutomaticSize = Enum.AutomaticSize.Y
UI.teamLabel.BackgroundColor3 = C.item
UI.teamLabel.BackgroundTransparency = 0
corner(UI.teamLabel, 7)
do
    local p = Instance.new("UIPadding")
    p.PaddingTop, p.PaddingBottom = UDim.new(0, 6), UDim.new(0, 6)
    p.PaddingLeft, p.PaddingRight = UDim.new(0, 8), UDim.new(0, 8)
    p.Parent = UI.teamLabel
end
place(UI.teamLabel)

function UI.refreshTeam()
    local lines = {}
    local leader = Team.leader()
    local function line(id, name, state, weather, job, at, alive)
        table.insert(lines, string.format("%s %s  •  %s  •  %s  •  %s%s",
            id == leader and "★" or (alive and "●" or "○"), tostring(name), tostring(state),
            tostring(weather), tostring(job or ""):sub(1, 8),
            alive and "" or ("  (parada há " .. agoText(at) .. ")")))
    end
    line(Team.me, player.Name .. " (você)", Team.state, Team.weather, game.JobId, os.time(), true)
    for id, d in pairs(Team.members) do
        line(id, d.name, d.state, d.weather, d.job, d.at, d.alive)
    end
    UI.teamLabel.Text = table.concat(lines, "\n")
end

section("SERVIDORES SALVOS (CACHE)",
    "Servidores já checados por TODAS as contas: nenhuma entra neles até apagar. Entrar, Editar (anotação) ou X (remover para a equipe).")
num("Apagar depois de (min)", "0 = nunca apaga sozinho", "expireMin", 5, function()
    cleanCache()
    if UI.refreshList then UI.refreshList() end
end)
toggle("Mostrar só com o clima procurado", nil, "onlyTarget", function()
    if UI.refreshList then UI.refreshList() end
end)
UI.cacheInfo = label(body, "", 10, C.sub, Enum.Font.Gotham)
UI.cacheInfo.Size = UDim2.new(1, -6, 0, 16)
place(UI.cacheInfo)
bigButton("APAGAR OS SEM O CLIMA PROCURADO", nil, function()
    for job, e in pairs(Team.union()) do
        if not e.rec.hit and not isTarget(e.rec.w) then
            S.servers[job] = nil
            S.tomb[job] = os.time()
        end
    end
    unionAt = 0
    save()
    Team.write()
    UI.refreshList()
end)
bigButton("APAGAR TUDO (EQUIPE TODA)", C.danger, function()
    Team.clearAll()
    UI.refreshList()
end)

local list = Instance.new("Frame")
list.Size = UDim2.new(1, -6, 0, 0)
list.AutomaticSize = Enum.AutomaticSize.Y
list.BackgroundTransparency = 1
do
    local l = Instance.new("UIListLayout")
    l.Padding = UDim.new(0, 4)
    l.SortOrder = Enum.SortOrder.LayoutOrder
    l.Parent = list
end
place(list)

function UI.refreshList()
    for _, c in ipairs(list:GetChildren()) do
        if c:IsA("GuiObject") then c:Destroy() end
    end
    local rows, total, hits = {}, 0, 0
    for job, u in pairs(Team.union()) do
        local rec = u.rec
        total += 1
        local good = rec.hit or isTarget(rec.w)
        if good then hits += 1 end
        if not S.onlyTarget or good then
            table.insert(rows, {job = job, rec = rec, good = good, by = u.by})
        end
    end
    table.sort(rows, function(a, b)
        if a.good ~= b.good then return a.good end
        return (a.rec.t or 0) > (b.rec.t or 0)
    end)
    UI.cacheInfo.Text = string.format("%d servidores salvos  •  %d com %s", total, hits, S.target)
    for i, e in ipairs(rows) do
        if i > 40 then break end
        local r = Instance.new("Frame")
        r.Size = UDim2.new(1, 0, 0, 40)
        r.BackgroundColor3 = e.good and C.hit or C.item
        r.LayoutOrder = i
        corner(r, 7)
        r.Parent = list
        local here = e.job == game.JobId and "  (aqui)" or ""
        local t1 = label(r, string.format("%s  •  %s%s", e.rec.w or "?", e.job:sub(1, 8), here), 11, C.text,
            Enum.Font.GothamBold)
        t1.Size = UDim2.new(1, -150, 0, 16)
        t1.Position = UDim2.fromOffset(8, 4)
        t1.TextTruncate = Enum.TextTruncate.AtEnd
        local extra = "há " .. agoText(e.rec.t) .. "  •  " .. tostring(e.by)
            .. (e.rec.p and ("  •  " .. e.rec.p .. " jog.") or "")
            .. ((e.rec.note and e.rec.note ~= "") and ("  •  " .. e.rec.note) or "")
        local t2 = label(r, extra, 9, C.sub, Enum.Font.Gotham)
        t2.Size = UDim2.new(1, -150, 0, 14)
        t2.Position = UDim2.fromOffset(8, 21)
        t2.TextTruncate = Enum.TextTruncate.AtEnd
        smallButton(r, "Entrar", C.on, 50, -142, function() joinServer(e.job) end)
        smallButton(r, "Editar", nil, 50, -88, function()
            -- troca a linha por uma caixa para escrever a anotacao
            local box = Instance.new("TextBox")
            box.Size = UDim2.new(1, -150, 0, 24)
            box.Position = UDim2.fromOffset(8, 8)
            box.BackgroundColor3 = C.bg
            box.Text = e.rec.note or ""
            box.PlaceholderText = "anotação (Enter salva)"
            box.TextColor3 = C.text
            box.Font = Enum.Font.Gotham
            box.TextSize = 11
            box.ClearTextOnFocus = false
            box.ZIndex = 3
            box.Parent = r
            corner(box, 6)
            box:CaptureFocus()
            box.FocusLost:Connect(function()
                if not S.servers[e.job] then
                    S.servers[e.job] = {w = e.rec.w, t = e.rec.t, hit = e.rec.hit, p = e.rec.p, note = ""}
                end
                S.servers[e.job].note = box.Text
                e.rec.note = box.Text
                unionAt = 0
                Team.write()
                save()
                UI.refreshList()
            end)
        end)
        smallButton(r, "X", C.danger, 28, -34, function()
            Team.remove(e.job)
            UI.refreshList()
        end)
    end
end

----------------------------------------------------------------
-- JANELA DO CONSOLE (o que esta acontecendo, ao vivo)
----------------------------------------------------------------
local con = Instance.new("Frame")
con.Size = UDim2.fromOffset(460, 340)
con.Position = (S.conX >= 0) and UDim2.fromOffset(S.conX, S.conY) or UDim2.new(0.5, 180, 0, 60)
con.BackgroundColor3 = C.bg
con.Visible = S.conOpen
con.Parent = gui
corner(con, 12)

local conHeader = Instance.new("TextButton")
conHeader.Size = UDim2.new(1, 0, 0, 34)
conHeader.BackgroundColor3 = C.header
conHeader.Text = ""
conHeader.AutoButtonColor = false
conHeader.Parent = con
corner(conHeader, 12)
local conTitle = label(conHeader, "RX CONSOLE", 12, C.text, Enum.Font.GothamBlack)
conTitle.Size = UDim2.new(1, -200, 1, 0)
conTitle.Position = UDim2.fromOffset(12, 0)

local function conButton(text, x, w, color, fn)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(w, 22)
    b.Position = UDim2.new(1, x, 0.5, -11)
    b.BackgroundColor3 = color or C.item
    b.Text = text
    b.TextColor3 = C.text
    b.Font = Enum.Font.GothamBold
    b.TextSize = 10
    b.Parent = conHeader
    corner(b, 6)
    connect(b.MouseButton1Click, fn)
end

-- pesquisa (lupa)
local search = Instance.new("TextBox")
search.Size = UDim2.new(1, -16, 0, 24)
search.Position = UDim2.fromOffset(8, 40)
search.BackgroundColor3 = C.item
search.Text = ""
search.PlaceholderText = "🔍  pesquisar no console (ex.: TELEPORTE, falhou, Aurora)"
search.TextColor3 = C.text
search.PlaceholderColor3 = C.sub
search.Font = Enum.Font.Gotham
search.TextSize = 11
search.TextXAlignment = Enum.TextXAlignment.Left
search.ClearTextOnFocus = false
search.Parent = con
corner(search, 6)
do
    local p = Instance.new("UIPadding")
    p.PaddingLeft = UDim.new(0, 8)
    p.Parent = search
end

local conScroll = Instance.new("ScrollingFrame")
conScroll.Size = UDim2.new(1, -16, 1, -76)
conScroll.Position = UDim2.fromOffset(8, 70)
conScroll.BackgroundColor3 = Color3.fromRGB(11, 12, 18)
conScroll.BorderSizePixel = 0
conScroll.ScrollBarThickness = 6
conScroll.ScrollBarImageColor3 = C.accent
conScroll.ScrollingDirection = Enum.ScrollingDirection.Y
conScroll.CanvasSize = UDim2.new()
conScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
conScroll.Parent = con
corner(conScroll, 8)
do
    local l = Instance.new("UIListLayout")
    l.SortOrder = Enum.SortOrder.LayoutOrder
    l.Parent = conScroll
    local p = Instance.new("UIPadding")
    p.PaddingTop, p.PaddingBottom = UDim.new(0, 4), UDim.new(0, 4)
    p.PaddingLeft, p.PaddingRight = UDim.new(0, 6), UDim.new(0, 8)
    p.Parent = conScroll
end

local KIND_COLOR = {
    TELEPORTE = Color3.fromRGB(120, 180, 255), LISTA = Color3.fromRGB(170, 170, 190),
    RESERVA = Color3.fromRGB(190, 160, 255), CLIMA = Color3.fromRGB(110, 220, 150),
    DISCORD = Color3.fromRGB(255, 200, 100), STATUS = Color3.fromRGB(210, 215, 230),
}
local function lineColor(line)
    if line:find("falh", 1, true) or line:find("limitou", 1, true) or line:find("erro", 1, true) then
        return Color3.fromRGB(255, 120, 120)
    end
    local kind = line:match("%[(%u+)%]")
    return KIND_COLOR[kind] or Color3.fromRGB(200, 210, 230)
end

-- uma etiqueta por linha (assim a barra de rolagem cresce certo)
local conDirty, follow = true, true
function UI.pushLog()
    conDirty = true
end
-- se voce subir a rolagem, para de descer sozinho; voltando para o fim, volta a seguir
connect(conScroll:GetPropertyChangedSignal("CanvasPosition"), function()
    local bottom = conScroll.AbsoluteCanvasSize.Y - conScroll.AbsoluteWindowSize.Y
    follow = conScroll.CanvasPosition.Y >= bottom - 30
end)
connect(search:GetPropertyChangedSignal("Text"), function() conDirty = true end)

task.spawn(function()
    while not unloaded do
        if conDirty and con.Visible then
            conDirty = false
            for _, c in ipairs(conScroll:GetChildren()) do
                if c:IsA("TextLabel") then c:Destroy() end
            end
            local q = search.Text:lower()
            local shown = {}
            for i = #LOGS, 1, -1 do
                local line = LOGS[i]
                if q == "" or line:lower():find(q, 1, true) then
                    table.insert(shown, 1, line)
                    if #shown >= 150 then break end
                end
            end
            for i, line in ipairs(shown) do
                local l = Instance.new("TextLabel")
                l.Size = UDim2.new(1, 0, 0, 0)
                l.AutomaticSize = Enum.AutomaticSize.Y
                l.BackgroundTransparency = 1
                l.Text = line
                l.TextColor3 = lineColor(line)
                l.Font = Enum.Font.Code
                l.TextSize = 11
                l.TextWrapped = true
                l.TextXAlignment = Enum.TextXAlignment.Left
                l.LayoutOrder = i
                l.Parent = conScroll
            end
            if follow then
                task.wait() -- deixa a rolagem calcular o tamanho novo
                conScroll.CanvasPosition = Vector2.new(0, 1e7) -- vai para o fim
            end
        end
        task.wait(0.25)
    end
end)

conButton("LIMPAR", -186, 56, nil, function()
    table.clear(LOGS)
    conDirty = true
end)
conButton("COPIAR", -126, 56, nil, function()
    if setclipboard then pcall(setclipboard, table.concat(LOGS, "\n")) end
    clog("CONSOLE", "copiado para a área de transferência")
end)
conButton("FECHAR", -66, 58, C.danger, function()
    con.Visible = false
    S.conOpen = false
    save()
end)

----------------------------------------------------------------
-- FECHAR E ARRASTAR
----------------------------------------------------------------
local function unload()
    if unloaded then return end
    save()
    unloaded = true
    pcall(function() RunService:Set3dRenderingEnabled(true) end)
    for _, c in ipairs(connections) do pcall(function() c:Disconnect() end) end
    pcall(function() gui:Destroy() end)
    genv.RXW_Unload = nil
end
genv.RXW_Unload = unload

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.fromOffset(26, 26)
closeBtn.Position = UDim2.new(1, -34, 0.5, -13)
closeBtn.BackgroundColor3 = C.item
closeBtn.Text = "X"
closeBtn.TextColor3 = C.text
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 13
closeBtn.Parent = header
corner(closeBtn, 7)
local logBtn = Instance.new("TextButton")
logBtn.Size = UDim2.fromOffset(44, 26)
logBtn.Position = UDim2.new(1, -84, 0.5, -13)
logBtn.BackgroundColor3 = C.item
logBtn.Text = "LOG"
logBtn.TextColor3 = C.text
logBtn.Font = Enum.Font.GothamBold
logBtn.TextSize = 11
logBtn.Parent = header
corner(logBtn, 7)
connect(logBtn.MouseButton1Click, function()
    con.Visible = not con.Visible
    S.conOpen = con.Visible
    if con.Visible then UI.pushLog() end
    save()
end)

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

local function draggable(handle, frame, kx, ky)
    local drag, start, pos = false, nil, nil
    connect(handle.InputBegan, function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            drag, start, pos = true, i.Position, frame.Position
        end
    end)
    connect(UIS.InputChanged, function(i)
        if drag and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - start
            frame.Position = UDim2.new(pos.X.Scale, pos.X.Offset + d.X, pos.Y.Scale, pos.Y.Offset + d.Y)
        end
    end)
    connect(UIS.InputEnded, function(i)
        if drag and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            drag = false
            S[kx], S[ky] = math.floor(frame.AbsolutePosition.X), math.floor(frame.AbsolutePosition.Y)
            save()
        end
    end)
end
draggable(header, win, "winX", "winY")
draggable(conHeader, con, "conX", "conY")

----------------------------------------------------------------
-- LOOPS
----------------------------------------------------------------
cleanCache()
UI.refreshList()
save()

-- status e limpeza do cache
task.spawn(function()
    local n = 0
    while not unloaded do
        pcall(function()
            local w = readWeather()
            local total, free = poolStats()
            local cd = crawl.cooldownUntil - now()
            statusBox.Text = string.format("Clima aqui: %s\nProcurado: %s\nReserva: %d servidores (%d com vaga)  •  %.1fs/pedido%s\n%s",
                w or "carregando...", S.target, total, free, crawl.interval,
                cd > 0 and string.format("  •  pausa %ds", math.ceil(cd)) or "", UI.msg)
            n += 1
            if n % 30 == 0 then -- a cada ~30s apaga os vencidos e atualiza os tempos
                if cleanCache() > 0 then save() end
                UI.refreshList()
            end
        end)
        task.wait(1)
    end
end)

clog("INICIO", VERSION .. " carregado no servidor " .. game.JobId)
Team.claim, Team.state = "", S.hunting and "procurando" or "parado"
task.spawn(function()
    local lastLeader
    while not unloaded do
        pcall(function()
            Team.weather = readWeather() or Team.weather
            if not S.hunting and not Team.state:find("ACHOU", 1, true) then Team.state = "parado" end
            Team.read()
            Team.write()
            unionAt = 0
            local leader = Team.leader()
            if leader ~= lastLeader then
                clog("EQUIPE", leader == Team.me and "esta conta é a líder (pede a lista de servidores)"
                    or ("líder: " .. tostring((Team.members[leader] or {}).name or leader)))
                lastLeader = leader
            end
            if UI.refreshTeam then UI.refreshTeam() end
        end)
        task.wait(2)
    end
end)
if S.hunting then task.spawn(hunt) end
print("[RX WEATHER] " .. VERSION .. " carregado")
