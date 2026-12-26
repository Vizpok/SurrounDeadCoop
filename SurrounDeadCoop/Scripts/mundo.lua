-- Experiencia, construccion y camas de los invitados.
local U = require("util")
local Correo = require("correo")
local Ganchos = require("ganchos")
local Inventario = require("inventario")

local Mundo = {}

local ZOMBI = "/Game/AI/Zombies/BP_MasterZombie.BP_MasterZombie_C"
local CONSTRUIR = "/Game/Blueprints/Components/BuildingComponent.BuildingComponent_C"
local CAMA = "/Game/Blueprints/Components/BedComponent.BedComponent_C"
local MUEBLE = "/Game/Blueprints/BuildingSystem/Actors/Buildable_MASTER.Buildable_MASTER_C"
local TIENDA = "/Game/Blueprints/BuildingSystem/Actors/Tents/BuildableMaster_Tent.BuildableMaster_Tent_C"

local MENSAJE, BAJA, CONSTRUIDO = 14, 1, 2
local TRAS_ABRIR_MS = 50     -- el juego anota de donde sale la pieza justo despues de avisar
local BUSCAR_PIEZA = 200     -- cm: puede haberse movido un poco de una PC a otra
local PIEZA_LEJOS = 1500

local contados, obras, cuenta
local origen      -- invitado: el cofre del que sale la pieza que esta colocando, si no es su mochila
local camaPropia  -- anfitrion: su pantalla de dormir
local ultimoMando -- invitado: el suyo, para el resumen

function Mundo.reiniciar()
    ultimoMando, origen, camaPropia = nil, nil, nil
    contados = {} -- zombis cuya baja ya se conto
    obras = {}    -- [cuerpo del invitado] = { da, sitio } de lo que esta colocando
    cuenta = { bajas = 0, piezas = 0, camas = 0, experiencia = 0 }
end
Mundo.reiniciar()

-- Experiencia ----------------------------------------------------------------------------

-- El juego da siempre la baja y la experiencia al jugador 0, que es el anfitrion.
local function alMorirZombi(zombi, autor)
    local cuerpo, nombre = autor:get(), zombi:GetFullName()
    if contados[nombre] or not U.deInvitado(cuerpo) then return end
    contados[nombre] = true
    cuenta.bajas = cuenta.bajas + 1
    Correo.enviar(cuerpo.Controller, { { MENSAJE, BAJA } }, false, true)
end

local function sumarBaja(mando)
    ultimoMando = mando
    local nivel = mando.LevellingComponent
    -- La misma cuenta que hace el juego con el anfitrion.
    nivel:AddXP((4 + math.random() * 4) * nivel.CurrentLevel * nivel.MultiplyValue, false, {})
    mando.ZombieKills = mando.ZombieKills + 1
    cuenta.experiencia = cuenta.experiencia + 1
end

-- Construir --------------------------------------------------------------------------------

local function cofreDe(cuerpo)
    local cofre
    U.intentar("mirar de donde sale la pieza", function()
        local raiz = cuerpo.JigContextMenuComp.RootContainer
        if U.valido(raiz) and U.valido(raiz.JigMultiplayerComp) then cofre = raiz.JigMultiplayerComp end
    end)
    return cofre
end

-- La pieza elegida solo se apunta en la PC del invitado: el anfitrion recibia "coloca esto
-- aqui" sin saber que era, y no aparecia nada.
local function alElegirPieza(componente, objeto, reemplaza)
    local cuerpo, da = componente:GetOwner(), objeto:get()
    if reemplaza:get() == true or not U.valido(da) or not U.esMio(cuerpo) then return end
    local ruta = U.ruta(da)
    Ganchos.despues(TRAS_ABRIR_MS, "contar la pieza elegida", function()
        if not U.existe(cuerpo) or not U.valido(cuerpo.Controller) then return end
        local texto = ruta
        origen = nil
        if U.valido(componente.PickupRef) then
            local p = componente.PickupRef:K2_GetActorLocation()
            texto = string.format("%s %.0f %.0f %.0f", ruta, p.X, p.Y, p.Z)
        else
            origen = cofreDe(cuerpo)
        end
        Correo.pedir(cuerpo.Controller, "construir", texto)
    end)
end

local function alPedirObra(mando, texto)
    local ruta, x, y, z = texto:match("^(%S+) (%-?%d+) (%-?%d+) (%-?%d+)$")
    ruta = ruta or texto:match("^%S+$")
    local cuerpo = mando:K2_GetPawn()
    if not ruta or not U.deInvitado(cuerpo) then return end
    local da = Inventario.objetoDe(ruta)
    if not da or not U.valido(da.BuildActorClass) then return end
    local sitio = x and { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) } or nil
    if sitio and U.distancia(sitio, cuerpo:K2_GetActorLocation()) > PIEZA_LEJOS then return end
    cuerpo.BuildingComponent.DARef = da
    obras[cuerpo:GetFullName()] = { da = ruta, sitio = sitio }
end

-- La pieza estaba en el suelo: se gasta la del anfitrion, que es la de verdad.
local function gastarPieza(obra)
    local mejor, cerca = nil, BUSCAR_PIEZA
    for _, p in ipairs(FindAllOf("BP_BuildablePickup_C") or {}) do
        if U.existe(p) then
            local d, da = U.distancia(p:K2_GetActorLocation(), obra.sitio), p.BP_JigPickupComponent.ItemDataAsset
            if d < cerca and U.valido(da) and U.ruta(da) == obra.da then mejor, cerca = p, d end
        end
    end
    if mejor then mejor:PickupBuildFromGround() end
end

local function alConstruir(componente)
    local cuerpo = componente:GetOwner()
    if not U.deInvitado(cuerpo) then return end
    local obra = obras[cuerpo:GetFullName()]
    obras[cuerpo:GetFullName()] = nil
    if not obra then return end
    componente.DARef = nil -- si no, otro clic a la vez pondria una segunda pieza gratis
    cuenta.piezas = cuenta.piezas + 1
    Correo.enviar(cuerpo.Controller, { { MENSAJE, CONSTRUIDO } }, false, true)
    if obra.sitio then
        Ganchos.fuera("gastar pieza del suelo", function() gastarPieza(obra) end)
    end
end

-- El juego solo gasta la pieza y sale del modo construir en la PC que la coloca de verdad.
local function terminarObra(mando)
    local cuerpo = mando:K2_GetPawn()
    if not U.esMio(cuerpo) then return end
    local c, mochila = cuerpo.BuildingComponent, cuerpo.BP_JigMultiplayer
    local id = c.BuildUID
    if not U.valido(c.PickupRef) and (id.A ~= 0 or id.B ~= 0 or id.C ~= 0 or id.D ~= 0) then
        local de = U.valido(origen) and origen or mochila
        mochila:SERVER_RequestConsumeItem(de, { A = id.A, B = id.B, C = id.C, D = id.D }, 1, "")
    end
    c:Event_StopBuildMode() -- al final: borra las dos cosas
end

-- Camas ------------------------------------------------------------------------------------

-- El juego abre la pantalla de dormir en la PC del anfitrion, la use quien la use, y pisa la
-- que el pudiera tener abierta.
local function usarCama(cuerpo)
    local propia, ajena = U.esMio(cuerpo), U.deInvitado(cuerpo)
    if not propia and not ajena then return end
    local hud = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerController(cuerpo, 0):GetHUD()
    local pantalla = U.valido(hud) and U.valido(hud.SleepUI) and hud.SleepUI:IsInViewport() and hud.SleepUI or nil
    if propia then
        camaPropia = pantalla
    elseif pantalla and U.valido(camaPropia) and camaPropia:IsInViewport() then
        if pantalla:GetFullName() ~= camaPropia:GetFullName() then
            pantalla:RemoveFromParent()
            hud.SleepUI = camaPropia
        end
    elseif pantalla then
        hud:ShowSleepWidget(false)
        cuenta.camas = cuenta.camas + 1
    end
end

local function alIrALaCama(componente)
    local cama, clase = componente:GetOwner(), U.buscar(MUEBLE)
    if not U.valido(cama) then return end
    if clase and cama:IsA(clase) then return usarCama(cama.CurrentActor) end
    -- Los sacos del mapa no son muebles: solo avisan en la PC de quien los usa.
    usarCama(U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerCharacter(cama, 0))
end

local function alUsarTienda(_, opcion, quien)
    if opcion:get().TagName:ToString() == "Jig.InteractOptions.Option3" then usarCama(quien:get()) end
end

function Mundo.enganchar()
    Ganchos.poner("anfitrion", ZOMBI, "Death", alMorirZombi)
    Ganchos.poner("invitado", CONSTRUIR, "Event_LaunchBuildMode", alElegirPieza)
    Ganchos.poner("anfitrion", CONSTRUIR, "SpawnBuild", alConstruir)
    Ganchos.poner("anfitrion", CAMA, "GoToBed", alIrALaCama)
    Ganchos.poner("anfitrion", TIENDA, "OnServerExecuteInteract", alUsarTienda)
    Correo.atender("construir", alPedirObra)
    Correo.recibir({ [MENSAJE] = function(valor, _, mando)
        if valor == BAJA then sumarBaja(mando) elseif valor == CONSTRUIDO then terminarObra(mando) end
    end })
end

function Mundo.resumen()
    local texto = string.format("mundo: %d bajas y %d piezas de invitados, %d camas cerradas (anfitrion); %d bajas sumadas (invitado)",
        cuenta.bajas, cuenta.piezas, cuenta.camas, cuenta.experiencia)
    U.intentar("leer la experiencia", function()
        local nivel = ultimoMando and U.existe(ultimoMando) and ultimoMando.LevellingComponent
        if U.valido(nivel) then
            texto = string.format("%s; nivel %s, experiencia %.0f, por sumar %.0f", texto,
                tostring(nivel.CurrentLevel), nivel.CurrentXP, nivel.BufferXP)
        end
    end)
    return texto
end

return Mundo
