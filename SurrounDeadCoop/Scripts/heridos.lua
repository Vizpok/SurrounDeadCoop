-- Caer herido en vez de morir, y reanimar a un companero.
--
-- Solo en cooperativo y si queda alguien en pie para ayudar. El herido se sienta en el suelo,
-- no recibe dano y los zombis lo dejan. Si alguien se agacha a su lado unos segundos, se
-- levanta con parte de la vida; si no llega nadie a tiempo, muere como siempre.
-- Todo lo decide el anfitrion; a los invitados se les cuenta por mensajes.
local U = require("util")
local Config = require("config")
local Correo = require("correo")

local Heridos = {}
Heridos.REVISION_MS = 500

local HERIDO = 10 -- mensaje: segundos que le quedan + 1000 * porcentaje; 0 = ya no lo esta
local DESPEDIDAS = 4 -- veces que se repite el 0, por si alguno se pierde
local SIN_NOTICIAS_MS = 4000
local ANDANDO, SIN_MOVERSE, NADANDO = 1, 0, 4
local SENTADO = "/Game/Character/Anims/Interaction/Chr_SittingFloor_Montage"
local OBJETIVO = "ZombieCanAttack" -- etiqueta del juego: a quien atacan los zombis

local caidos    -- anfitrion: [nombre] = { cuerpo, ms, ayudaMs, adios, etiqueta }
local vistos    -- todos: [nombre] = { cuerpo, segundos, porcentaje, ms, quieto }
local rematando -- anfitrion: el cuerpo que muere de verdad ahora mismo
local enganchado = false
local cuenta

-- Lo pone main.lua: devuelve los personajes de todos los jugadores.
Heridos.cuerpos = function() return {} end

function Heridos.reiniciar()
    caidos, vistos, rematando = {}, {}, nil
    cuenta = { caidas = 0, reanimados = 0, rematados = 0 }
end
Heridos.reiniciar()

local function vivo(cuerpo) return U.existe(cuerpo) and cuerpo["PlayerDead?"] ~= true end

local function estaCaido(cuerpo)
    local c = caidos[cuerpo:GetFullName()]
    return c ~= nil and not c.adios
end

local function distancia(a, b) return U.distancia(a:K2_GetActorLocation(), b:K2_GetActorLocation()) end

local function hayAlguienEnPie(menos)
    local suyo = menos:GetFullName()
    for _, c in ipairs(Heridos.cuerpos()) do
        if vivo(c) and c:GetFullName() ~= suyo and not estaCaido(c) then return true end
    end
    return false
end

-- Anfitrion -------------------------------------------------------------------

-- Los zombis solo atacan a quien lleva la etiqueta. Se cambia por otra y se guarda el sitio.
local function quitarEtiqueta(cuerpo)
    local etiquetas = cuerpo.Tags
    for i = 1, #etiquetas do
        if etiquetas[i]:ToString() == OBJETIVO then
            etiquetas[i] = FName("Herido")
            return i
        end
    end
    return nil
end

local function sentar(cuerpo)
    local postura = U.buscar(SENTADO .. ".Chr_SittingFloor_Montage")
    if not postura then
        LoadAsset(SENTADO)
        postura = U.buscar(SENTADO .. ".Chr_SittingFloor_Montage")
    end
    if not postura then return end
    local actual = cuerpo:GetCurrentMontage()
    if U.valido(actual) and actual:GetAddress() == postura:GetAddress() then return end
    cuerpo:Svr_Montage(postura, 1, true)
end

local function levantarDelSuelo(cuerpo)
    local postura = U.buscar(SENTADO .. ".Chr_SittingFloor_Montage")
    if postura then cuerpo:Svr_StopMontage(postura, true) end
end

-- Al caer y al levantarse: si no, seguiria perdiendo vida por la herida vieja.
local function dejarDeSangrar(cuerpo)
    local m = cuerpo.MedicalComponent
    if m["Bleed?"] == true then m:Time_Bleed() end
    if m["HeavyBleed?"] == true then m:Time_HeavyBleed() end
end

local function caer(cuerpo)
    local c = { cuerpo = cuerpo, ms = Config.SEGUNDOS_HERIDO * 1000, ayudaMs = 0 }
    caidos[cuerpo:GetFullName()] = c
    cuenta.caidas = cuenta.caidas + 1
    cuerpo.MedicalComponent["CanTakeDamage?"] = false
    U.intentar("esconder de los zombis", function() c.etiqueta = quitarEtiqueta(cuerpo) end)
    U.intentar("dejar de sangrar", function() dejarDeSangrar(cuerpo) end)
    U.aviso("Un jugador ha caído herido. Agáchate a su lado para reanimarlo.")
end

-- Se llama cuando el juego acaba de calcular un golpe y aun no lo ha restado. Si es mortal,
-- se deja la vida justa para que quede en 1.
local function alRecibirGolpe(cuerpo, bruto, final)
    if U.modo(cuerpo) ~= "anfitrion" or not vivo(cuerpo) or estaCaido(cuerpo) then return end
    if rematando == cuerpo:GetFullName() or cuerpo["InVehicle?"] == true then return end
    -- La armadura solo puede bajar el golpe: si el valor final no es creible, vale el bruto.
    local golpe = type(final) == "number" and final > 0 and final <= bruto and final or bruto
    local medico = cuerpo.MedicalComponent
    if medico.Health - golpe > 0 or not hayAlguienEnPie(cuerpo) then return end
    medico.Health = golpe + 1
    caer(cuerpo)
end

function Heridos.enganchar()
    if enganchado then return end
    enganchado = true
    U.intentar("enganchar golpes", function()
        RegisterHook(U.PERSONAJE .. ":CalculatePlayerDamage", function(contexto, bruto, _, final)
            U.intentar("caer herido", function()
                local ok, valor = pcall(function() return final:get() end)
                alRecibirGolpe(contexto:get(), bruto:get(), ok and valor or nil)
            end)
        end)
    end)
end

local function devolver(c)
    local cuerpo = c.cuerpo
    cuerpo.MedicalComponent["CanTakeDamage?"] = true
    if c.etiqueta then
        U.intentar("volver a ser visible", function() cuerpo.Tags[c.etiqueta] = FName(OBJETIVO) end)
    end
    U.intentar("levantar", function() levantarDelSuelo(cuerpo) end)
    c.adios = DESPEDIDAS
end

local function reanimar(c)
    local medico = c.cuerpo.MedicalComponent
    medico.Health = medico.MaxHealth * Config.VIDA_AL_REANIMAR
    devolver(c)
    U.intentar("dejar de sangrar", function() dejarDeSangrar(c.cuerpo) end)
    c.cuerpo:SendHealthToClient(medico.Health)
    cuenta.reanimados = cuenta.reanimados + 1
    U.aviso("Jugador reanimado.")
end

local function rematar(c)
    devolver(c)
    c.cuerpo.MedicalComponent.Health = 1
    rematando = c.cuerpo:GetFullName()
    U.intentar("morir de las heridas", function()
        U.buscar("/Script/Engine.Default__GameplayStatics"):ApplyDamage(c.cuerpo, 10000, nil, nil,
            U.buscar("/Script/Engine.DamageType"))
    end)
    rematando = nil
    cuenta.rematados = cuenta.rematados + 1
end

local function quienAyuda(c)
    for _, otro in ipairs(Heridos.cuerpos()) do
        if vivo(otro) and not estaCaido(otro) and otro.bIsCrouched == true
            and distancia(otro, c.cuerpo) <= Config.DISTANCIA_REANIMAR then return otro end
    end
    return nil
end

local function revisarCaido(c)
    c.cuerpo.MedicalComponent.Health = 1 -- ni la regeneracion ni las vendas lo levantan
    U.intentar("sentar", function() sentar(c.cuerpo) end)
    if quienAyuda(c) then
        c.ayudaMs = c.ayudaMs + Heridos.REVISION_MS -- mientras le ayudan no se desangra
        if c.ayudaMs >= Config.SEGUNDOS_REANIMAR * 1000 then reanimar(c) end
    else
        c.ayudaMs = 0
        c.ms = c.ms - Heridos.REVISION_MS
        if c.ms <= 0 or not hayAlguienEnPie(c.cuerpo) then rematar(c) end
    end
end

local function anotar(cuerpo, valor)
    local nombre = cuerpo:GetFullName()
    local v = vistos[nombre] or { cuerpo = cuerpo }
    vistos[nombre] = v
    v.segundos, v.porcentaje, v.ms = valor % 1000, math.floor(valor / 1000), 0
end

local function revisarAnfitrion(invitados)
    for nombre, c in pairs(caidos) do
        if not vivo(c.cuerpo) then
            caidos[nombre] = nil
        else
            U.intentar("revisar herido", function()
                if not c.adios then revisarCaido(c) end
                if not vivo(c.cuerpo) then return end
                local valor = 0
                if not c.adios then
                    valor = math.max(1, math.ceil(c.ms / 1000))
                        + 1000 * math.floor(c.ayudaMs / (Config.SEGUNDOS_REANIMAR * 10))
                end
                anotar(c.cuerpo, valor)
                for _, g in ipairs(invitados) do Correo.enviar(g.mando, { { HERIDO, valor, c.cuerpo } }, true) end
            end)
            if c.adios then
                c.adios = c.adios - 1
                if c.adios <= 0 then caidos[nombre] = nil end
            end
        end
    end
end

-- Todos -----------------------------------------------------------------------

function Heridos.engancharMensajes()
    Correo.recibir({ [HERIDO] = function(valor, cuerpo) if cuerpo then anotar(cuerpo, valor) end end })
end

-- Nadando no se le puede parar cambiando el modo: el agua se lo volveria a poner.
local function dejarDeNadar(v, m)
    if m.MaxSwimSpeed > 0 then v.nado = m.MaxSwimSpeed end
    m.MaxSwimSpeed = 0
    m:StopMovementImmediately()
end

-- Cada PC mueve a su propio personaje: es ella la que tiene que dejarlo quieto.
local function sujetar(v, propio)
    if not propio or v.cuerpo:GetFullName() ~= propio:GetFullName() then return end
    local m = v.cuerpo.CharacterMovement
    if v.segundos > 0 then
        v.quieto = true
        if m.MovementMode == ANDANDO then m:DisableMovement() end -- si esta cayendo, que caiga
        if m.MovementMode == NADANDO then dejarDeNadar(v, m) end
    elseif v.quieto then
        v.quieto = false
        -- Sentado en un coche tampoco se mueve, pero eso es cosa del coche.
        if m.MovementMode == SIN_MOVERSE and v.cuerpo["InVehicle?"] ~= true then m:SetMovementMode(ANDANDO, 0) end
        if v.nado then m.MaxSwimSpeed, v.nado = v.nado, nil end
    end
end

-- propio: el personaje de esta PC, o nil.
function Heridos.revisar(modo, invitados, propio)
    if modo == "solo" then return end
    if modo == "anfitrion" then revisarAnfitrion(invitados) end
    for nombre, v in pairs(vistos) do
        v.ms = v.ms + Heridos.REVISION_MS
        if not vivo(v.cuerpo) then
            vistos[nombre] = nil
        else
            if v.ms > SIN_NOTICIAS_MS then v.segundos = 0 end
            U.intentar("sujetar al herido", function() sujetar(v, propio) end)
            if v.segundos == 0 and v.ms > SIN_NOTICIAS_MS then vistos[nombre] = nil end
        end
    end
end

-- Para las pantallas: { segundos, porcentaje } o nil.
function Heridos.estado(cuerpo)
    local v = U.existe(cuerpo) and vistos[cuerpo:GetFullName()]
    return v and v.segundos > 0 and v or nil
end

function Heridos.resumen()
    return string.format("heridos: %d caidas, %d reanimados, %d no llego nadie (anfitrion)",
        cuenta.caidas, cuenta.reanimados, cuenta.rematados)
end

return Heridos
