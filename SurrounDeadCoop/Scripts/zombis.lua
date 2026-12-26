-- Muerte del zombi en la PC del invitado.
--
-- El anfitrion ejecuta BP_MasterZombie:Death() y replica "IsDead?". En el invitado eso
-- llama a "OnRep_IsDead?", que en el juego esta vacia. Aqui se hace lo que falta: la
-- parte VISUAL de Death(), con los mismos valores. Experiencia, contador de bajas,
-- logros de Steam e IA se omiten a proposito: son cosa del anfitrion.
local U = require("util")

local Zombis = {}

Zombis.CLASE = "/Game/AI/Zombies/BP_MasterZombie.BP_MasterZombie_C"
Zombis.ONREP = Zombis.CLASE .. ":OnRep_IsDead?"

-- Valores leidos del bytecode de Death()
local CANAL_VISIBILIDAD, CANAL_JUEGO_10 = 3, 23
local IGNORAR, BLOQUEAR = 0, 2
local COLISION_Y_FISICA = 3

local vigilados = {} -- [nombre completo] = { actor, vistoVivo }
local muertes = 0
local hookPuesto = false

function Zombis.reiniciar()
    vigilados = {}
    muertes = 0
end

local function paso(nombre, accion) U.intentar("muerte: " .. nombre, accion) end

local function destruir(zombi, campo)
    local comp = zombi[campo]
    if U.valido(comp) then comp:K2_DestroyComponent(zombi) end
end

local function sonidoDeMuerte(zombi)
    local cue, sonido = zombi.Zombie_Cue, zombi.DeathSound
    if not (U.valido(cue) and U.valido(sonido)) then return end
    local p = cue:K2_GetComponentLocation()
    local gs = U.buscar("/Script/Engine.Default__GameplayStatics")
    gs:PlaySoundAtLocation(zombi, sonido, { X = p.X, Y = p.Y, Z = p.Z },
        { Pitch = 0, Yaw = 0, Roll = 0 }, 1.0, 1.0, 0.0, nil, nil, nil, nil)
end

local function aplicarMuerte(zombi, conSonido)
    paso("capsula", function() destruir(zombi, "CapsuleComponent") end)
    paso("ragdoll", function()
        local malla = zombi.Mesh
        malla:SetCollisionResponseToChannel(CANAL_VISIBILIDAD, BLOQUEAR) -- se puede registrar
        malla:SetCollisionResponseToChannel(CANAL_JUEGO_10, IGNORAR)
        malla:SetCollisionEnabled(COLISION_Y_FISICA)
        malla:SetSimulatePhysics(true)
    end)
    paso("variable Dead", function() zombi.Dead = true end)
    paso("fuego", function()
        destruir(zombi, "BurningEffect")
        zombi.IsBurning = false
    end)
    if conSonido then paso("sonido", function() sonidoDeMuerte(zombi) end) end
    paso("grunidos", function()
        if U.valido(zombi.Zombie_Cue) then zombi.Zombie_Cue:Stop() end
    end)
    paso("marcador", function() destruir(zombi, "Marker") end)
    paso("movimiento", function()
        zombi.CharacterMovement:StopMovementImmediately()
        zombi.CharacterMovement:DisableMovement()
    end)
    paso("animacion", function()
        local anim = zombi.Mesh:GetAnimInstance()
        if U.valido(anim) then anim:DeathState(true) end
    end)
    paso("particulas", function()
        for _, campo in ipairs({ "ZombieMist", "BloodSpitFX" }) do
            local fx = zombi[campo]
            if U.valido(fx) then fx:Deactivate() end
        end
    end)
end

local function revisar(nombre)
    local v = vigilados[nombre]
    if not v then return end
    if not U.valido(v.actor) then
        vigilados[nombre] = nil
    elseif v.actor["IsDead?"] == true then
        vigilados[nombre] = nil -- antes de aplicar: nunca se repite
        aplicarMuerte(v.actor, v.vistoVivo)
        muertes = muertes + 1
        U.detalle("Muerte aplicada a %s", nombre)
    else
        v.vistoVivo = true
    end
end

-- Aviso inmediato. Solo se puede enganchar con la clase ya en memoria, por eso se
-- hace al ver el primer zombi. Si fallara, la revision periodica cubre lo mismo.
local function ponerHook()
    if hookPuesto then return end
    hookPuesto = true
    U.intentar("enganchar OnRep_IsDead?", function()
        RegisterHook(Zombis.ONREP, function(contexto)
            U.intentar("aviso de muerte", function()
                -- En el anfitrion no hay nada vigilado, asi que no hace nada.
                revisar(contexto:get():GetFullName())
            end)
        end)
    end)
end

-- Se llama justo DESPUES del BeginPlay de cada zombi.
function Zombis.alNacer(zombi, modo)
    if modo ~= "invitado" then return end
    ponerHook()
    vigilados[zombi:GetFullName()] = { actor = zombi, vistoVivo = false }
end

function Zombis.revisarTodos()
    local nombres = {}
    for nombre in pairs(vigilados) do nombres[#nombres + 1] = nombre end
    for _, nombre in ipairs(nombres) do
        U.intentar("revisar zombi", function() revisar(nombre) end)
    end
end

function Zombis.resumen()
    local n = 0
    for _ in pairs(vigilados) do n = n + 1 end
    return string.format("zombis (invitado): %d vigilados, %d muertes aplicadas", n, muertes)
end

return Zombis
