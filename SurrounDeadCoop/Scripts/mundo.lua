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
local COFRE = "/Game/Blueprints/BuildingSystem/Actors/Containers/BuildableMaster_Container.BuildableMaster_Container_C"

local MENSAJE, BAJA, CONSTRUIDO, MOVER, MOVIDO, SIN_NOMBRE, CON_COSAS = 14, 1, 2, 3, 4, 5, 6
local TRAS_ABRIR_MS = 50     -- el juego anota de donde sale la pieza justo despues de avisar
local BUSCAR_PIEZA = 200     -- cm: puede haberse movido un poco de una PC a otra
local PIEZA_LEJOS = 1500

local contados, obras, cuenta
local movidas     -- anfitrion: [cuerpo] = mueble que ese jugador esta cambiando de sitio
local origen      -- invitado: el cofre del que sale la pieza que esta colocando, si no es su mochila
local camaPropia  -- anfitrion: su pantalla de dormir
local ventanaPropia -- anfitrion: [campo del juego] = la ventana que abrio el
local devolverRaton = function() end
local ultimoMando -- invitado: el suyo, para el resumen

function Mundo.reiniciar()
    ultimoMando, origen, camaPropia, ventanaPropia = nil, nil, nil, {}
    contados = {} -- zombis cuya baja ya se conto
    obras = {}    -- [cuerpo del invitado] = { da, sitio } de lo que esta colocando
    movidas = {}
    cuenta = { movidos = 0, bajas = 0, piezas = 0, camas = 0, experiencia = 0 }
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

local function dejarDeMover(cuerpo)
    local c = cuerpo.BuildingComponent
    c["ReplacingObject?"] = false
    c.ReplacingActor = nil
    movidas[cuerpo:GetFullName()] = nil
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
    dejarDeMover(cuerpo) -- si cancelo antes un cambio de sitio, el anfitrion no se entero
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

-- Mover muebles ----------------------------------------------------------------------------

-- Mientras se mueve, el juego quita el choque al mueble, y solo lo devuelve al soltarlo. Si el
-- jugador muere antes, se quedaria atravesable y sin poder usarse.
local function vigilarMover(cuerpo, mueble)
    Ganchos.despues(1000, "vigilar el mueble que se mueve", function()
        if U.existe(cuerpo) and cuerpo["PlayerDead?"] ~= true then
            local r = cuerpo.BuildingComponent.ReplacingActor
            local sigue = U.valido(r) and U.existe(mueble) and r:GetFullName() == mueble:GetFullName()
            if sigue then vigilarMover(cuerpo, mueble) end
        elseif U.existe(mueble) then
            mueble:SetActorEnableCollision(true)
        end
    end)
end

-- El juego abre el modo de mover siempre al jugador 0, que es el anfitrion, lo pida quien lo
-- pida. Se le cierra a el y se abre en la PC de quien lo pidio.
local function alMoverMueble(mueble)
    local quien = mueble.CurrentActor
    if U.esMio(quien) then
        movidas[quien:GetFullName()] = mueble
        vigilarMover(quien, mueble)
    end
    if not U.deInvitado(quien) then return end
    local anfitrion = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerCharacter(mueble, 0)
    if U.esPersonaje(anfitrion) then
        local suyo = anfitrion.BuildingComponent
        if U.valido(suyo.ReplacingActor) and suyo.ReplacingActor:GetFullName() == mueble:GetFullName() then
            suyo:Event_StopBuildMode()
        end
    end
    -- Con esto, cuando el invitado elija el sitio, el juego mueve el mueble en vez de crear otro.
    local c, nombre = quien.BuildingComponent, quien:GetFullName()
    c["ReplacingObject?"] = true
    c.ReplacingActor = mueble
    movidas[nombre], obras[nombre] = mueble, nil
    Correo.enviar(quien.Controller, { { MENSAJE, MOVER, mueble } }, false, true)
end

local function abrirMover(mando, mueble)
    local cuerpo = mando:K2_GetPawn()
    if not mueble or not U.esMio(cuerpo) or not U.valido(mueble.PickupDataAsset) then return end
    local c = cuerpo.BuildingComponent
    c:Event_LaunchBuildMode(mueble.PickupDataAsset, true, mueble)
    c.RotationZ = mueble:K2_GetActorRotation().Yaw
    vigilarMover(cuerpo, mueble)
end

-- true si lo que se acaba de colocar es un mueble de un invitado que solo cambiaba de sitio.
local function alSoltarMueble(cuerpo)
    if not U.esPersonaje(cuerpo) then return false end
    local mueble = movidas[cuerpo:GetFullName()]
    movidas[cuerpo:GetFullName()] = nil
    if not mueble then return false end
    if U.existe(mueble) then
        -- Un mueble no suele moverse: sin esto, los demas lo seguirian viendo donde estaba.
        mueble:SetReplicateMovement(true)
        mueble:FlushNetDormancy()
        mueble:ForceNetUpdate()
        cuenta.movidos = cuenta.movidos + 1
    end
    if not U.deInvitado(cuerpo) then return false end
    dejarDeMover(cuerpo)
    Correo.enviar(cuerpo.Controller, { { MENSAJE, MOVIDO } }, false, true)
    return true
end

local function terminarDeMover(mando)
    local cuerpo = mando:K2_GetPawn()
    if U.esMio(cuerpo) then cuerpo.BuildingComponent:Event_StopBuildMode() end
end

-- Cambiar el nombre y recoger algo con cosas dentro abren una ventana, y tambien le salia al
-- anfitrion. Se le cierra, y a quien lo pidio se le explica. El juego solo recuerda la ultima
-- ventana: si el anfitrion ya tenia una suya, hay que devolversela o no podria cerrarla.
local VENTANAS = {
    ["Jig.InteractOptions.Option2"] = { campo = "ChangeNameWidget", aviso = SIN_NOMBRE,
        cerrar = function(hud) hud:ShowChangeObjectNameWidget(false, nil) end },
    ["Jig.InteractOptions.Option4"] = { campo = "YesNoUI", aviso = CON_COSAS,
        cerrar = function(hud) hud:YesAndNoUI(false, FText(""), {}) end },
}

local function enPantalla(ventana) return U.valido(ventana) and ventana:IsInViewport() and ventana or nil end

local function cerrarVentanaAjena(mueble, opcion, quien)
    local v = VENTANAS[opcion]
    local mia = U.esMio(quien)
    if not v or not (mia or U.deInvitado(quien)) then return end
    local mando = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerController(mueble, 0)
    local hud = mando:GetHUD()
    if not U.valido(hud) then return end
    local abierta = enPantalla(hud[v.campo])
    if mia then
        ventanaPropia[v.campo] = abierta
        return
    end
    if not abierta then return end
    local propia = enPantalla(ventanaPropia[v.campo])
    if propia and propia:GetFullName() == abierta:GetFullName() then return end -- el invitado no abrio ninguna
    if propia then
        abierta:RemoveFromParent()
        hud[v.campo] = propia
    else
        v.cerrar(hud)
        devolverRaton(mando) -- el juego se lo quita aunque tuviera el inventario abierto
    end
    Correo.enviar(quien.Controller, { { MENSAJE, v.aviso } }, false, true)
end

local function alUsarCofre(cofre, opcion, quien)
    cerrarVentanaAjena(cofre, opcion:get().TagName:ToString(), quien:get())
end

local function alConstruir(componente)
    local cuerpo = componente:GetOwner()
    if alSoltarMueble(cuerpo) or not U.deInvitado(cuerpo) then return end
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

local function alUsarTienda(tienda, opcion, quien)
    local cual = opcion:get().TagName:ToString()
    if cual == "Jig.InteractOptions.Option3" then usarCama(quien:get())
    elseif cual == "Jig.InteractOptions.Option4" then cerrarVentanaAjena(tienda, cual, quien:get()) end
end

-- No quedan tipos de mensaje: desde este valor son de vehiculos.lua.
Mundo.LIBRES = 16
Mundo.otrosAvisos = function() end

-- alCerrar(mando): devuelve el raton al anfitrion si lo estaba usando.
function Mundo.enganchar(alCerrar)
    devolverRaton = alCerrar or devolverRaton
    Ganchos.poner("anfitrion", ZOMBI, "Death", alMorirZombi)
    Ganchos.poner("invitado", CONSTRUIR, "Event_LaunchBuildMode", alElegirPieza)
    Ganchos.poner("anfitrion", CONSTRUIR, "SpawnBuild", alConstruir)
    Ganchos.poner("anfitrion", MUEBLE, "ReplacingObject", alMoverMueble)
    Ganchos.poner("anfitrion", COFRE, "OnServerExecuteInteract", alUsarCofre)
    Ganchos.poner("anfitrion", CAMA, "GoToBed", alIrALaCama)
    Ganchos.poner("anfitrion", TIENDA, "OnServerExecuteInteract", alUsarTienda)
    Correo.atender("construir", alPedirObra)
    Correo.recibir({ [MENSAJE] = function(valor, objeto, mando)
        if valor == BAJA then sumarBaja(mando)
        elseif valor == CONSTRUIDO then terminarObra(mando)
        elseif valor == MOVER then abrirMover(mando, objeto)
        elseif valor == MOVIDO then terminarDeMover(mando)
        elseif valor == SIN_NOMBRE then U.aviso("Solo el anfitrión puede cambiar el nombre de los contenedores.")
        elseif valor == CON_COSAS then U.aviso("Vacía el contenedor antes de recogerlo.")
        elseif valor >= Mundo.LIBRES then Mundo.otrosAvisos(valor, objeto, mando) end
    end })
end

function Mundo.resumen()
    local texto = string.format("mundo: %d bajas, %d piezas de invitados y %d muebles movidos, %d camas cerradas (anfitrion); %d bajas sumadas (invitado)",
        cuenta.bajas, cuenta.piezas, cuenta.movidos, cuenta.camas, cuenta.experiencia)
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
