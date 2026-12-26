-- Zombis iguales en las dos PCs: mismo aspecto y ataques a la vista.
--
-- El juego sortea malla, material, tamano y tipo en cada PC, y las animaciones de
-- ataque solo se ven en la del anfitrion. Aqui el anfitrion mira como es cada zombi
-- cercano al invitado y que animacion hace, y se lo cuenta. El aspecto se repite cada
-- pocos segundos: si un envio se pierde o llega pronto, el siguiente lo arregla.
--
-- Dano, infeccion y radiacion siguen siendo cosa del anfitrion: en el invitado los
-- zombis son solo imagen.
local U = require("util")
local Config = require("config")
local Correo = require("correo")

local Red = {}

Red.JEFE = "/Game/AI/Zombies/Boss/BP_ZombieBoss.BP_ZombieBoss_C"
Red.REVISION_ASPECTO_MS = 500

local ZOMBI = "/Game/AI/Zombies/BP_MasterZombie.BP_MasterZombie_C"
local GOLPE = "/Game/Animations/Notifies/AnimNotify_BeginEvent"

-- Tipos de mensaje. Los que llevan zombi van siempre justo antes de los que no.
local ASPECTO, MALLA, MATERIAL, ANIMADO, MONTAJE = 1, 2, 3, 4, 5
local CADAVER_X, CADAVER_Y, CADAVER_Z = 11, 12, 13

-- El juego decide el tipo de zombi entre 1 y 1,25 s despues de nacer.
local EDAD_MINIMA_MS = 2000
local REPETIR_MS = 10000
local PRIMERAS_VECES = 3        -- las primeras repeticiones van seguidas
local REPETIR_PRIMERAS_MS = 2000
local CAIDA_MS = 1500           -- lo que tarda un muerto en quedarse quieto
local CADAVER_LEJOS = 150       -- centimetros; menos diferencia no se nota ni estorba
-- Veces por segundo que se manda cada zombi. El juego pide 100, como a un jugador: una horda se
-- comia la conexion entera.
local CERCA, FRECUENCIA_CERCA, FRECUENCIA_LEJOS = 4000, 40, 20
local MAXIMO_POR_REVISION = 12  -- demasiados mensajes juntos cortarian la conexion

-- El numero que viaja es la posicion en esta lista (0 = normal).
local TIPOS = { "Acidic", "Crawler", "Grenadier", "Screamer", "Sprinter", "ToughenedCrawler", "UltraRadiated" }
local NUMERO = {}
for i, nombre in ipairs(TIPOS) do NUMERO[nombre] = i end
local TEMPORIZADORES = { "Event_Rad", "Event_Screamer", "Event_Grenadier" }
local OPORTUNIDADES = { "Crawler", "Sprinter", "UltraRadiated", "Acidic", "Grenadier", "Screamer" }

-- Huesos que esconde cada caso
local SIN_PIERNA = { { "calf_l", "Foot_R" }, { "calf_r", "Foot_L" } }
local GRITON = { "lowerarm_l", "lowerarm_r", "Jaw" }

local propios     -- anfitrion: [nombre] = { actor, edad, espera, envios, cerca, tipo, montaje, posicion, muerto, fijo }
local recibidos   -- invitado:  [nombre] = { actor, edad, tipo }
local elegido     -- invitado:  { zombi, valor } del ultimo mensaje con zombi
local cuenta
local golpesBloqueados = false -- true cuando es seguro reproducir ataques en el invitado

function Red.reiniciar()
    propios, recibidos, elegido = {}, {}, nil
    cuenta = { aspectos = 0, animaciones = 0, recibidos = 0, vistas = 0, golpes = 0, fijos = 0, movidos = 0 }
end
Red.reiniciar()

local function ksl()
    return U.buscar("/Script/Engine.Default__KismetSystemLibrary") or error("no existe KismetSystemLibrary")
end

local function esMaster(zombi)
    local clase = U.buscar(ZOMBI)
    return clase ~= nil and zombi:IsA(clase)
end

local function mismo(a, b)
    return U.valido(a) and U.valido(b) and a:GetAddress() == b:GetAddress()
end

local function esDinamico(material)
    return material:GetClass():GetFullName():find("MaterialInstanceDynamic", 1, true) ~= nil
end

-- Para dar color a los ojos el juego crea una copia del material en memoria. Esa copia no
-- existe en la otra PC; el material del que sale, si.
local function materialBase(malla)
    local m = malla:GetMaterial(0)
    local conOjos = U.valido(m) and esDinamico(m)
    for _ = 1, 4 do
        if not U.valido(m) or not esDinamico(m) then break end
        m = m.Parent
    end
    return U.valido(m) and m or nil, conOjos
end

-- Anfitrion: mirar ------------------------------------------------------------

-- El juego no guarda el tipo en ninguna variable: se reconoce por lo que cambia cada uno.
local function averiguarTipo(zombi)
    if zombi.Default_AlertMovementSpeed == 100 then
        local duro = zombi.DamageComponent["CanHeadshot1Shot?"] == false
        return NUMERO[duro and "ToughenedCrawler" or "Crawler"]
    end
    if U.valido(zombi.ZombieMist) then return NUMERO.UltraRadiated end
    if zombi["CanAttack?"] == false then return NUMERO.Screamer end
    if zombi.TimeBetweenAttacksMin == 1 then return NUMERO.Sprinter end
    if U.valido(zombi.BloodSpitFX) then return NUMERO.Acidic end
    local malla = zombi.Mesh:GetSkinnedAsset()
    if U.valido(malla) and malla:GetFullName():lower():find("zombie_grenadier", 1, true) then
        return NUMERO.Grenadier
    end
    return 0
end

local function medida(escala) -- pasos de 0,005 hasta 5,1
    return math.max(0, math.min(1023, math.floor(escala * 200 + 0.5)))
end

-- [ ancho 10 bits | alto 10 | tipo 3 | pierna 2 | ojos 1 ] = 26 bits
local function empaquetar(ancho, alto, tipo, pierna, ojos)
    return (((medida(ancho) * 1024 + medida(alto)) * 8 + tipo) * 4 + pierna) * 2 + (ojos and 1 or 0)
end

local function desempaquetar(v)
    local function sacar(n)
        local r = v % n
        v = math.floor(v / n)
        return r
    end
    local ojos, pierna, tipo, alto, ancho = sacar(2), sacar(4), sacar(8), sacar(1024), sacar(1024)
    return { ancho = ancho / 200, alto = alto / 200, tipo = tipo, pierna = pierna, ojos = ojos == 1 }
end

-- Un punto del mapa, en centimetros, como numero sin signo.
local CERO = math.floor(Correo.VALOR_MAXIMO / 2)
local function aNumero(cm) return math.max(0, math.min(Correo.VALOR_MAXIMO, math.floor(cm + 0.5) + CERO)) end

local function enviarAspecto(z, mandos)
    local zombi, malla = z.actor, z.actor.Mesh
    -- Se averigua en vida y se recuerda: al morir el juego borra algunas pistas.
    if not z.tipo or (z.tipo == 0 and zombi["IsDead?"] ~= true) then
        z.tipo = z.esMaster and averiguarTipo(zombi) or 0
    end
    local pierna = 0
    if z.tipo == NUMERO.Crawler or z.tipo == NUMERO.ToughenedCrawler then
        for i, huesos in ipairs(SIN_PIERNA) do
            if malla:IsBoneHiddenByName(FName(huesos[1])) then pierna = i end
        end
    end
    local material, ojos = materialBase(malla)
    local tam, forma = malla.RelativeScale3D, malla:GetSkinnedAsset()
    local valor = empaquetar(tam.X, tam.Z, z.tipo, pierna, ojos)
    for _, mando in ipairs(mandos) do
        local grupo = { { ASPECTO, valor, zombi } }
        if U.valido(forma) then grupo[#grupo + 1] = { MALLA, 0, forma } end
        if material then grupo[#grupo + 1] = { MATERIAL, 0, material } end
        Correo.enviar(mando, grupo)
        if z.muerto then
            local p = malla:K2_GetComponentLocation()
            Correo.enviar(mando, { { CADAVER_X, aNumero(p.X), zombi }, { CADAVER_Y, aNumero(p.Y) }, { CADAVER_Z, aNumero(p.Z) } })
        end
    end
    cuenta.aspectos = cuenta.aspectos + 1
end

-- Que invitados tienen a este zombi cerca, y a cuanto esta el que mas (al cuadrado).
local function cercanos(zombi, invitados)
    -- La malla y no el actor: al morir el juego destruye la capsula y el actor queda en 0,0,0.
    local p, lista, menor = zombi.Mesh:K2_GetComponentLocation(), {}, math.huge
    for _, g in ipairs(invitados) do
        local x, y = p.X - g.sitio.X, p.Y - g.sitio.Y
        local d = x * x + y * y
        if d <= Config.DISTANCIA_ZOMBIS ^ 2 then lista[#lista + 1] = g.mando end
        menor = math.min(menor, d)
    end
    return #lista > 0 and lista or nil, menor
end

-- Al morir, el actor queda en 0,0,0: Unreal lo cree lejisimos y a los 5 segundos lo borra de
-- la PC del invitado, con su botin. Mientras haya un invitado cerca, se le obliga a enviarlo.
local function cuidarCadaver(z)
    if z.actor["IsDead?"] ~= true then return end
    if not z.muerto then
        z.muerto, z.envios, z.espera = true, 0, CAIDA_MS -- contar donde ha caido
    end
    local fijo = z.cerca ~= nil
    if fijo == (z.fijo or false) then return end
    z.actor.bAlwaysRelevant, z.fijo = fijo, fijo
    if fijo then cuenta.fijos = cuenta.fijos + 1 end
end

local function revisarPropio(nombre, z, invitados, puedeEnviar)
    if not U.valido(z.actor) then propios[nombre] = nil return false end
    z.edad = z.edad + Red.REVISION_ASPECTO_MS
    z.espera = z.espera - Red.REVISION_ASPECTO_MS
    local antes = z.cerca
    z.cerca = nil
    if #invitados > 0 then
        local distancia
        z.cerca, distancia = cercanos(z.actor, invitados)
        local frecuencia = distancia < CERCA ^ 2 and FRECUENCIA_CERCA or FRECUENCIA_LEJOS
        if frecuencia ~= z.frecuencia then
            z.frecuencia = frecuencia
            U.intentar("frecuencia del zombi", function() z.actor:SetNetUpdateFrequency(frecuencia) end)
        end
    end
    cuidarCadaver(z)
    if not z.cerca then return false end
    if not antes then z.envios, z.espera = 0, 0 end -- al volver a verlo, desde el principio
    if not Config.ASPECTO_ZOMBI or not puedeEnviar or z.espera > 0 or z.edad < EDAD_MINIMA_MS then return false end
    z.envios = z.envios + 1
    z.espera = z.envios < PRIMERAS_VECES and REPETIR_PRIMERAS_MS or REPETIR_MS
    U.intentar("enviar aspecto", function() enviarAspecto(z, z.cerca) end)
    return true
end

-- invitados: lista de { mando, sitio } con los que ya tienen personaje.
function Red.revisar(invitados)
    for nombre, r in pairs(recibidos) do
        r.edad = r.edad + Red.REVISION_ASPECTO_MS
        if not U.valido(r.actor) then
            recibidos[nombre] = nil
        elseif not r.master and not r.registrable and r.actor["IsDead?"] == true then
            -- Los jefes: su muerte ya se ve, pero sin esto el juego no deja registrarlos.
            r.registrable, r.actor.Dead = true, true
        end
    end
    local nombres, enviados = {}, 0
    for nombre in pairs(propios) do nombres[#nombres + 1] = nombre end
    -- El que mas lleva esperando, primero: con muchos zombis ninguno se queda sin turno.
    table.sort(nombres, function(a, b)
        local ea, eb = propios[a].espera, propios[b].espera
        if ea ~= eb then return ea < eb end
        return a < b
    end)
    for _, nombre in ipairs(nombres) do
        U.intentar("revisar aspecto", function()
            if revisarPropio(nombre, propios[nombre], invitados, enviados < MAXIMO_POR_REVISION) then
                enviados = enviados + 1
            end
        end)
    end
end

local function revisarAnimacion(z)
    if not U.valido(z.actor) or z.actor["IsDead?"] == true then z.montaje = nil return end
    local montaje = z.actor:GetCurrentMontage()
    if not U.valido(montaje) then z.montaje = nil return end
    local direccion = montaje:GetAddress()
    local posicion = z.actor.Mesh:GetAnimInstance():Montage_GetPosition(montaje)
    -- Si es la misma pero ha vuelto atras, es otro ataque con la misma animacion.
    local nueva = z.montaje ~= direccion or posicion < z.posicion
    z.montaje, z.posicion = direccion, posicion
    if not nueva then return end
    local ms = math.max(0, math.min(Correo.VALOR_MAXIMO, math.floor(posicion * 1000)))
    for _, mando in ipairs(z.cerca) do
        if U.valido(mando) then
            Correo.enviar(mando, { { ANIMADO, ms, z.actor }, { MONTAJE, 0, montaje } }, true)
        end
    end
    cuenta.animaciones = cuenta.animaciones + 1
end

function Red.revisarAnimaciones()
    for _, z in pairs(propios) do
        if z.cerca then U.intentar("enviar animacion", function() revisarAnimacion(z) end) end
    end
end

-- Invitado: aplicar -----------------------------------------------------------

local function paso(nombre, accion) U.intentar("aspecto: " .. nombre, accion) end

-- El golpe va dentro de la animacion: esta pieza arranca la busqueda de a quien ha dado.
-- En el invitado se anula en cuanto se crea, antes de que llegue a buscar.
local function bloquearGolpes()
    if golpesBloqueados then return end
    U.intentar("bloquear golpes en el invitado", function()
        local clase = GOLPE .. "." .. GOLPE:match("[^/]+$") .. "_C"
        if not U.buscar(clase) then LoadAsset(GOLPE) end
        RegisterHook(clase .. ":Received_NotifyBegin", function(contexto, malla)
            U.intentar("anular golpe", function()
                local quien = malla:get():GetOwner()
                if not U.valido(quien) or not recibidos[quien:GetFullName()] then return end
                ksl():K2_ClearTimer(quien, contexto:get().EventName:ToString())
                cuenta.golpes = cuenta.golpes + 1
            end)
        end)
        golpesBloqueados = true
    end)
end

-- Segunda barrera: aunque algun golpe llegara a buscar, no haria nada.
local function volverInofensivo(zombi)
    zombi.AttackDamage = 0
    zombi["Radiation Damage"] = 0
    zombi["Chance for Rad Damage"] = 0
    zombi["Chance for Bleed"] = 0
    zombi["Chance for Heavy Bleed"] = 0
    zombi["Chance for Broken Bone"] = 0
    zombi.ChanceForInfection = 0
end

local function aplicarTipo(zombi, r, tipo)
    if tipo == 0 or r.tipo == tipo then return end
    r.tipo = tipo -- antes de aplicar: nunca se repite
    -- Los mismos eventos del juego: ojos, niebla, forma de andar...
    paso("tipo", function()
        if tipo == NUMERO.ToughenedCrawler then zombi["Archetype_Crawler"](zombi) end
        zombi["Archetype_" .. TIPOS[tipo]](zombi)
    end)
    -- ...pero sin lo que hacen cada segundo: irradiar, gritar o explotar.
    paso("temporizadores", function()
        for _, nombre in ipairs(TEMPORIZADORES) do ksl():K2_ClearTimer(zombi, nombre) end
    end)
    paso("inofensivo", function() volverInofensivo(zombi) end)
    if tipo == NUMERO.Crawler or tipo == NUMERO.ToughenedCrawler then
        -- En el invitado Unreal recoloca la malla cada instante: hay que decirle donde va.
        paso("altura del reptador", function()
            local giro = zombi:GetBaseRotationOffsetRotator()
            zombi:CacheInitialMeshOffset({ X = -3, Y = 0, Z = -32 },
                { Pitch = giro.Pitch, Yaw = giro.Yaw, Roll = giro.Roll })
        end)
    end
end

local function aplicarHuesos(malla, d)
    local ocultos = {}
    for _, h in ipairs(SIN_PIERNA[d.pierna] or {}) do ocultos[h] = true end
    if d.tipo == NUMERO.Screamer then for _, h in ipairs(GRITON) do ocultos[h] = true end end
    for _, grupo in ipairs({ SIN_PIERNA[1], SIN_PIERNA[2], GRITON }) do
        for _, h in ipairs(grupo) do
            local hueso = FName(h)
            local oculto = malla:IsBoneHiddenByName(hueso) == true
            if ocultos[h] and not oculto then malla:HideBoneByName(hueso, 0)
            elseif oculto and not ocultos[h] then malla:UnHideBoneByName(hueso) end
        end
    end
end

-- Devuelve la ficha del zombi si ya se le puede tocar.
local function fichaLista(zombi)
    local r = U.valido(zombi) and recibidos[zombi:GetFullName()]
    if r and r.edad >= EDAD_MINIMA_MS then return r end
end

local recibir = {}

recibir[ASPECTO] = function(valor, zombi)
    elegido = nil
    local r = zombi and fichaLista(zombi)
    if not r then return end -- aun no existe aqui, o el juego lo esta vistiendo: habra otro envio
    local d = desempaquetar(valor)
    elegido = { zombi = zombi, datos = d, master = r.master }
    cuenta.recibidos = cuenta.recibidos + 1
    if r.master and zombi["IsDead?"] ~= true then aplicarTipo(zombi, r, d.tipo) end
    paso("tamano", function()
        local t = zombi.Mesh.RelativeScale3D
        if medida(t.X) ~= medida(d.ancho) or medida(t.Z) ~= medida(d.alto) then
            zombi.Mesh:SetRelativeScale3D({ X = d.ancho, Y = d.ancho, Z = d.alto })
        end
    end)
end

recibir[MALLA] = function(_, malla)
    if not elegido or not elegido.datos or not malla or not U.valido(elegido.zombi) then return end
    local comp = elegido.zombi.Mesh
    paso("malla", function()
        if not mismo(comp:GetSkinnedAsset(), malla) then comp:SetSkinnedAssetAndUpdate(malla, false) end
    end)
    if elegido.master then paso("huesos", function() aplicarHuesos(comp, elegido.datos) end) end
end

recibir[MATERIAL] = function(_, material)
    if not elegido or not elegido.datos or not material or not U.valido(elegido.zombi) then return end
    local zombi = elegido.zombi
    paso("material", function()
        local actual, conOjos = materialBase(zombi.Mesh)
        local igual = mismo(actual, material)
        if not igual then zombi.Mesh:SetMaterial(0, material) end
        if elegido.master and elegido.datos.ojos and not (igual and conOjos) then
            local c = zombi.EyesEmissiveColour
            zombi:EyesColour({ R = c.R, G = c.G, B = c.B, A = c.A }, 10)
        end
    end)
end

-- Cada PC tira el cuerpo a su manera. Si cae en otro sitio, el invitado no lo encuentra.
recibir[CADAVER_X] = function(x, zombi)
    elegido = nil
    if zombi and recibidos[zombi:GetFullName()] then elegido = { zombi = zombi, x = x - CERO } end
end

recibir[CADAVER_Y] = function(y) if elegido then elegido.y = y - CERO end end

recibir[CADAVER_Z] = function(z)
    local e = elegido
    elegido = nil
    if not e or not e.y or not U.valido(e.zombi) or e.zombi["IsDead?"] ~= true then return end
    paso("sitio del cadaver", function()
        local malla = e.zombi.Mesh
        local p, d = malla:K2_GetComponentLocation(), { X = e.x, Y = e.y, Z = z - CERO }
        if (p.X - d.X) ^ 2 + (p.Y - d.Y) ^ 2 + (p.Z - d.Z) ^ 2 <= CADAVER_LEJOS ^ 2 then return end
        malla:K2_SetWorldLocation(d, false, {}, true)
        cuenta.movidos = cuenta.movidos + 1
    end)
end

recibir[ANIMADO] = function(ms, zombi)
    elegido = nil
    if zombi and recibidos[zombi:GetFullName()] then elegido = { zombi = zombi, inicio = ms / 1000 } end
end

recibir[MONTAJE] = function(_, montaje)
    local e = elegido
    elegido = nil
    if not e or not e.inicio or not montaje or not golpesBloqueados then return end
    if not U.valido(e.zombi) or e.zombi["IsDead?"] == true then return end
    local anim = e.zombi.Mesh:GetAnimInstance()
    if not U.valido(anim) then return end
    -- Algunas ya las pone el juego en las dos PCs, como salir de la tierra en las hordas.
    if mismo(e.zombi:GetCurrentMontage(), montaje)
        and math.abs(anim:Montage_GetPosition(montaje) - e.inicio) < 0.5 then return end
    e.zombi:PlayAnimMontage(montaje, 1.0, FName("None"))
    if e.inicio > 0.3 then anim:Montage_SetPosition(montaje, e.inicio) end
    cuenta.vistas = cuenta.vistas + 1
    local nombre = montaje:GetFullName():lower()
    if recibidos[e.zombi:GetFullName()].master and (nombre:find("attack", 1, true) or nombre:find("bite", 1, true)) then
        U.intentar("sonido de ataque", function()
            local sonido = e.zombi.AttackSound
            if not U.valido(sonido) then return end
            local p = e.zombi:K2_GetActorLocation()
            U.buscar("/Script/Engine.Default__GameplayStatics"):PlaySoundAtLocation(e.zombi, sonido,
                { X = p.X, Y = p.Y, Z = p.Z }, { Pitch = 0, Yaw = 0, Roll = 0 }, 1.0, 1.0, 0.0, nil, nil, nil, nil)
        end)
    end
end

function Red.engancharMensajes() Correo.recibir(recibir) end

-- Avisos de main.lua ----------------------------------------------------------

-- Justo DESPUES del BeginPlay de cada zombi o jefe.
function Red.alNacer(zombi, modo)
    local nombre, master = zombi:GetFullName(), esMaster(zombi)
    if modo == "anfitrion" then
        propios[nombre] = { actor = zombi, esMaster = master, edad = 0, espera = 0, envios = 0 }
    elseif modo == "invitado" and not zombi:HasAuthority() then
        recibidos[nombre] = { actor = zombi, master = master, edad = 0 }
        bloquearGolpes()
        if not master then return end
        paso("inofensivo", function() volverInofensivo(zombi) end)
        -- Sin sorteo propio: el tipo lo dira el anfitrion.
        if Config.ASPECTO_ZOMBI then
            paso("anular sorteo", function()
                for _, t in ipairs(OPORTUNIDADES) do zombi[t .. "ArchetypeChance"] = 0 end
            end)
        end
    end
end

function Red.resumen()
    local a, b = 0, 0
    for _ in pairs(propios) do a = a + 1 end
    for _ in pairs(recibidos) do b = b + 1 end
    return string.format("zombis en red: %d propios, %d aspectos y %d animaciones enviados, %d cadaveres conservados (anfitrion); "
        .. "%d recibidos, %d aspectos aplicados, %d animaciones vistas, %d golpes anulados, %d cadaveres recolocados (invitado)",
        a, cuenta.aspectos, cuenta.animaciones, cuenta.fijos, b, cuenta.recibidos, cuenta.vistas, cuenta.golpes, cuenta.movidos)
end

return Red
