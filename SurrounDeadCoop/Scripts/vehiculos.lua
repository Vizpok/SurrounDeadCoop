-- Coches: un asiento para cada uno, y que todos los vean moverse.
--
-- El juego sienta a quien sube en el sitio del conductor, solo en su PC. Con dos dentro, los
-- cuerpos chocaban en el mismo asiento y el coche salia volando, y las dos PCs creian conducir.
-- Aqui el anfitrion reparte los asientos: el primero conduce y los demas van sentados.
--
-- Un coche solo se mueve para todos si lo mueve el anfitrion. Cuando conduce un invitado, su PC
-- cuenta por donde va y el anfitrion lleva el suyo por el mismo camino.
--
-- Ademas cada PC creaba sus propios coches al azar: los del invitado no existian para nadie mas.
local U = require("util")
local Correo = require("correo")
local Ganchos = require("ganchos")
local Heridos = require("heridos")
local Inventario = require("inventario")

local Vehiculos = {}
Vehiculos.REVISION_MS = 50
Vehiculos.CLASE = "/Game/Blueprints/Vehicles/BP_VehicleMaster.BP_VehicleMaster_C"
Vehiculos.cuerpos = function() return {} end -- lo pone main.lua: los personajes de todos

local BOTON_COMPRAR = "/Game/UI/Widgets/Other/VehicleVendorButton.VehicleVendorButton_C"
local PULSADO = "BndEvt__VehicleVendorButton_Button_K2Node_ComponentBoundEvent_1_OnButtonClickedEvent__DelegateSignature"
local DINERO = "/Game/Inventory/Items/DataAssets/Currency/DA_Money.DA_Money"
local BIDON, HERRAMIENTAS = "DA_GasCan", "DA_VehicleRepairKit"
local SENTADO = "/Game/Character/Anims/Interaction/Chr_SitInCar_Montage"
local ZONAS = { "InRefuellingArea?", "InRepairingArea?", "InStorageArea?", "IsHeld" }

-- Valores del mensaje de mundo.lua que son para este modulo. Las respuestas a una subida llevan
-- ademas el numero de la peticion (una atrasada no vale para el coche siguiente) y la gasolina y
-- la vida del coche, de 0 a 100: valor + 32 * (numero + 256 * (gasolina + 128 * vida)).
local MENSAJE = 14
local LLENO, NO_EXISTE, COMPRADO, SIN_COMPRA, HERIDO, ASIENTO = 16, 17, 18, 19, 20, 20 -- ASIENTO + numero
local ESTADO = 25 -- gasolina y vida de un coche, sin que nadie haya subido
local SIN_SITIO, FRENA = 26, 27 -- por que no puede cambiar de asiento
local NUMEROS = 255

local CONDUCTOR, ASIENTOS, ATRAS, AGACHADO = 1, 4, 85, 30 -- los dos ultimos, en centimetros
local ANDANDO, SIN_MOVERSE = 1, 0
local IGNORAR, BLOQUEAR = 0, 2
local PEATON, CAMARA, CUERPO_FISICO, VEHICULO = 2, 4, 5, 6 -- canales de choque
local EN_EL_SITIO, COMO_ESTA = 2, 1 -- reglas para pegar una cosa a otra
local SIN_ESTORBAR = 4 -- visible, y los clics la atraviesan

local LENTA_MS, POSTURA_MS = 250, 1000
local ENVIO_MS, ENVIO_PARADO_MS = 100, 1000
local DESPEDIDA_MS = 1500  -- al bajarse, el coche aun rueda: se sigue contando un poco
local MARGEN_MS = 500      -- lo que tarda el juego en terminar de subir a alguien
local SIN_NOTICIAS_S, OLVIDAR_S = 1, 3
local LEJOS = 1500         -- cm entre el coche del invitado y el del anfitrion para ser el mismo
local COMPRAS_S, PRECIO_MAXIMO = 3, 100000
local MIRAR_S, ESTADO_MS = 0.3, 300
local ENTRE_CAMBIOS_S = 1    -- entre dos pulsaciones de la tecla de cambiar de asiento
local PARADO = 150           -- cm/s: mas deprisa no se suelta el volante
local ATASCO_MS, ATASCOS, QUIETO = 1000, 5, 20 -- pisando y por debajo de QUIETO (cm/s) = atascado
local CAMBIO_S = 3           -- para no cambiar de coche una y otra vez si las dos PCs no se aclaran

local mio        -- el viaje de esta PC: { cuerpo, coche, asiento, numero, ms, guia, sueno, envioMs, gasolina }
local despedida  -- invitado: el coche que acaba de dejar de conducir
local coches     -- anfitrion: [nombre] = coche
local viajes     -- anfitrion: [nombre del cuerpo] = { cuerpo, mando o nil, coche, asiento }
local guiados    -- anfitrion: [nombre del mando] = { mando, coche, p, r, v, w, giro, hora, ultima }
local exigidos   -- [nombre del coche] = { coche, si }
local marcados   -- [nombre del cuerpo] = true: se le ha dicho a su copia que va en coche
local compras    -- anfitrion: [nombre del mando] = hora
local lentaMs, posturaMs, raros
local numero, cambio
local mirado     -- invitado: hora de la ultima vez que pregunto por un coche
local avisando   -- anfitrion: [nombre del coche] = true mientras espera a contar como ha quedado
local cuenta

function Vehiculos.reiniciar()
    mio, despedida = nil, nil
    coches, viajes, guiados, exigidos, marcados, compras = {}, {}, {}, {}, {}, {}
    lentaMs, posturaMs, raros = 0, 0, 0
    numero, cambio, mirado, avisando = 0, -CAMBIO_S, -MIRAR_S, {}
    cuenta = { fantasmas = 0, subidas = 0, rechazos = 0, saltos = 0, rescates = 0, compras = 0, llenados = 0 }
end
Vehiculos.reiniciar()

-- Comun ------------------------------------------------------------------------------------

local function mismo(a, b) return a:GetFullName() == b:GetFullName() end
local function vivo(cuerpo) return U.existe(cuerpo) and cuerpo["PlayerDead?"] ~= true end
local function limitar(v, tope) return math.max(-tope, math.min(tope, v)) end
local function angulo(a) return (a + 180) % 360 - 180 end
local function largo(v) return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z) end
local function nada() return FName("None") end

local function propios(contexto)
    local mando = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerController(contexto, 0)
    local cuerpo = U.valido(mando) and mando:K2_GetPawn()
    return mando, U.esPersonaje(cuerpo) and cuerpo or nil
end

-- El coche en el que va sentado ese personaje, o nil.
local function cocheDe(cuerpo)
    local padre, clase = cuerpo:GetAttachParentActor(), U.buscar(Vehiculos.CLASE)
    return clase and U.existe(padre) and padre:IsA(clase) and padre or nil
end

-- Unreal solo escucha el gas y el volante de una copia si no exige que alguien la posea. Con
-- "si", esa copia ni se conduce desde aqui ni se queda frenada mientras otro la mueve.
local function exigir(coche, si)
    local nombre = coche:GetFullName()
    local e = exigidos[nombre]
    if (e and e.si or false) == si then return end
    coche.VehicleMovementComponent:SetRequiresControllerForInputs(si)
    exigidos[nombre] = si and { coche = coche, si = true } or nil
end

-- El juego solo guarda el sitio del conductor: los otros salen de el.
local function sitioDe(coche, asiento, agachado)
    local s = coche.PlayerLocation.RelativeLocation
    local detras, derecha = asiento > 2, asiento % 2 == 0
    return { X = s.X - (detras and ATRAS or 0), Y = derecha and -s.Y or s.Y, Z = s.Z - (agachado and AGACHADO or 0) }
end

-- Sin unir los cuerpos: unidos, el choque de quien va dentro empujaria al coche.
local function sentar(cuerpo, coche, asiento)
    cuerpo:K2_DetachFromActor(COMO_ESTA, COMO_ESTA, COMO_ESTA)
    cuerpo:K2_AttachToActor(coche, nada(), EN_EL_SITIO, EN_EL_SITIO, COMO_ESTA, false)
    cuerpo:K2_SetActorRelativeLocation(sitioDe(coche, asiento, cuerpo.bIsCrouched == true), false, {}, true)
    local m = cuerpo.CharacterMovement
    if m.MovementMode ~= SIN_MOVERSE then m:DisableMovement() end
end

local function postura()
    local p = U.buscar(SENTADO .. ".Chr_SitInCar_Montage")
    if p then return p end
    LoadAsset(SENTADO)
    return U.buscar(SENTADO .. ".Chr_SitInCar_Montage")
end

-- El juego avisa a todos de que alguien se sienta, pero no de que se levanta.
local function levantar(cuerpo)
    local p = postura()
    if p then cuerpo:Svr_StopMontage(p, true) end
end

local function derecho(cuerpo)
    cuerpo:K2_SetActorRotation({ Pitch = 0, Yaw = cuerpo:K2_GetActorRotation().Yaw, Roll = 0 }, false)
end

-- Quien conduce el coche en la PC del anfitrion: true si hay alguien al volante.
local function llevaConductor(coche)
    for _, v in pairs(viajes) do
        if v.asiento == CONDUCTOR and mismo(v.coche, coche) then return true end
    end
    for _, g in pairs(guiados) do
        if mismo(g.coche, coche) then return true end
    end
    return false
end

-- Gasolina y vida. Cada PC se las inventa al crear el coche: valen las del anfitrion.

local function porciento(n, tope) return tope > 0 and math.max(0, math.min(100, 100 * n / tope)) or 0 end

local function ponerGasolina(coche, p)
    local f = coche.FuelComponent
    f.CurrentFuel, f.Empty = f.MaxFuel * p / 100, p <= 0
end

-- Hacia arriba: con un 0 creeria que esta vacio o roto.
local function enteros(coche)
    local f, s = coche.FuelComponent, coche.VehicleHealthComponent
    return math.ceil(porciento(f.CurrentFuel, f.MaxFuel)), math.ceil(porciento(s.CurrentHealth, s.MaxHealth))
end

local function ponerVida(coche, p)
    local v = coche.VehicleHealthComponent
    v.CurrentHealth, coche["EngineOn?"] = v.MaxHealth * p / 100, p > 0
end

-- Invitado que conduce ---------------------------------------------------------------------

local function describir(coche)
    local p, r = coche:K2_GetActorLocation(), coche:K2_GetActorRotation()
    return string.format("%.1f %.1f %.1f %.1f %.1f %.1f", p.X, p.Y, p.Z, r.Pitch, r.Yaw, r.Roll)
end

-- -1 hasta que el anfitrion diga la suya: la de esta PC le vaciaria el deposito.
local function gasolinaDe(v)
    local f = v.coche.FuelComponent
    return v.gasolina and string.format("%.2f", porciento(f.CurrentFuel, f.MaxFuel)) or "-1"
end

local function contar(mando, v)
    local malla = v.coche.Mesh
    local vel, w = malla:GetPhysicsLinearVelocity(nada()), malla:GetPhysicsAngularVelocityInDegrees(nada()).Z
    v.envioMs = (v.envioMs or 0) + Vehiculos.REVISION_MS
    local quieto = largo(vel) < 5 and math.abs(w) < 1
    if v.envioMs < (quieto and v.quieto and ENVIO_PARADO_MS or ENVIO_MS) then return end
    v.envioMs, v.quieto = 0, quieto
    Correo.pedir(mando, "coche", string.format("mueve %s %.0f %.0f %.0f %.1f %.2f %s", describir(v.coche),
        vel.X, vel.Y, vel.Z, w, v.coche.VehicleMovementComponent:GetSteeringInput(), gasolinaDe(v)))
end

-- Unreal guarda el ultimo sitio que mando el anfitrion y sigue llevando el coche alli, aunque ya no se
-- le haga caso: lo dormia en cuanto arrancaba y solo se movian las ruedas. Elegir otra vez el modo
-- normal borra ese destino.
local function soltar(coche)
    U.intentar("soltar el coche", function() coche:SetPhysicsReplicationMode(0) end)
end

-- Mientras conduce, su coche va por libre: las correcciones del anfitrion llegan tarde y tirarian
-- de el hacia atras.
local function tomarVolante(v)
    if v.guia then return end
    local x = v.coche.VehicleMovementComponent
    v.guia, v.sueno = true, x.SleepThreshold
    x.SleepThreshold = 0
    v.coche:SetReplicateMovement(false)
    soltar(v.coche)
end

local function dejarVolante(v, mando)
    if not v.guia then return end
    v.guia = false
    if not U.existe(v.coche) then return end
    if mando then Correo.pedir(mando, "coche", "fin " .. describir(v.coche) .. " " .. gasolinaDe(v)) end
    v.coche.VehicleMovementComponent.SleepThreshold = v.sueno
    v.coche:SetReplicateMovement(true)
end

local function acabarDespedida(mando)
    local d = despedida
    despedida = nil
    if d then dejarVolante(d, mando) end
end

-- Como lo busca el anfitrion: clase y sitio.
local function cualEs(coche)
    local p = coche:K2_GetActorLocation()
    return string.format("%s %.1f %.1f %.1f", coche:GetClass():GetFullName():match("[%w_]+$"), p.X, p.Y, p.Z)
end

-- Pisa o gira y el coche no se mueve: se apunta por que, para el registro del anfitrion, y se quita
-- todo lo que puede estar sujetandolo. Cuenta tambien el volante: sin motor o sin gasolina el juego
-- pone el gas a 0.
local function vigilarAtasco(mando, v)
    local x, malla = v.coche.VehicleMovementComponent, v.coche.Mesh
    local rapidez = largo(malla:GetPhysicsLinearVelocity(nada()))
    local gas, freno, volante = x:GetThrottleInput(), x:GetBrakeInput(), x:GetSteeringInput()
    if rapidez > 100 and v.atascado then
        v.atascado = false
        Correo.pedir(mando, "coche", "atasco ya anda, a la de " .. v.atascos)
    end
    if rapidez > QUIETO or math.max(gas, freno, math.abs(volante)) < 0.1 then v.atascoMs = 0 return end
    v.atascoMs = (v.atascoMs or 0) + Vehiculos.REVISION_MS
    if v.atascoMs < ATASCO_MS or (v.atascos or 0) >= ATASCOS then return end
    v.atascoMs, v.atascos, v.atascado = 0, (v.atascos or 0) + 1, true
    U.intentar("medir el atasco", function()
        local f, s, r = v.coche.FuelComponent, v.coche.VehicleHealthComponent, v.coche.ReplicatedMovement
        local texto = string.format("gas %.2f freno %.2f volante %.2f mano %s marcha %s despierto %s vacio %s motor %s vida %.0f gasolina %.0f respuesta %s destino a %.1f cm dormido %s",
            gas, freno, volante, tostring(x:GetHandbrakeInput()), tostring(x:GetCurrentGear()), tostring(malla:IsAnyRigidBodyAwake()),
            tostring(f.Empty), tostring(v.coche["EngineOn?"]), s.CurrentHealth, f.CurrentFuel, tostring(v.gasolina),
            U.distancia(v.coche:K2_GetActorLocation(), r.Location), tostring(r.bSimulatedPhysicSleep))
        U.log("Coche atascado: %s", texto)
        Correo.pedir(mando, "coche", "atasco " .. texto)
    end)
    soltar(v.coche)
    x:SetHandbrakeInput(false)
    Correo.pedir(mando, "coche", "estado " .. cualEs(v.coche)) -- la respuesta repone vida, motor y gasolina
end

-- El viaje de esta PC ----------------------------------------------------------------------

-- elegido: ha cambiado de asiento con la tecla, no hace falta explicarselo.
local function ocuparAsiento(modo, cuerpo, coche, asiento, elegido)
    if mio and not mismo(mio.coche, coche) then mio = nil end
    local antes = mio and mio.asiento or CONDUCTOR -- donde sienta el juego a todos
    mio = mio or { cuerpo = cuerpo, coche = coche, ms = 0 }
    mio.asiento = asiento
    if asiento ~= antes then sentar(cuerpo, coche, asiento) end
    if asiento == CONDUCTOR then
        exigir(coche, false)
        if modo == "invitado" then
            tomarVolante(mio)
            coche.VehicleMovementComponent:SetSleeping(false)
        end
    else
        dejarVolante(mio)
        -- El juego lo ha puesto a gastar, y ya resta lo que cuenta el invitado que conduce.
        if modo == "anfitrion" then coche.FuelComponent:StopSpendFuel() end
        exigir(coche, modo == "invitado" or llevaConductor(coche))
        if antes == CONDUCTOR and not elegido then U.aviso("Vas de pasajero. Pulsa G para cambiar de asiento.") end
    end
end

-- Lo que hace el juego al bajar, para cuando no lo ha hecho el.
local function quedarseFuera(cuerpo)
    cuerpo["InVehicle?"] = false
    cuerpo.VehicleDrivingComponent.Vehicle = nil
    U.intentar("devolver la camara", function() cuerpo:ResetVehicleCameraArmLength() end)
    U.intentar("ponerse derecho", function() derecho(cuerpo) end)
    U.intentar("devolver las armas", function() cuerpo:SetWeaponsAndBackpackVisibility(false) end) -- es "esconder"
    U.intentar("devolver la mira", function()
        if not U.valido(cuerpo.InGameUI) then return end
        cuerpo.InGameUI.CrosshairBox:SetVisibility(SIN_ESTORBAR)
        if cuerpo["HoldingFirearm?"] == true then cuerpo:UpdateAmmoCount() end
    end)
    local m = cuerpo.CharacterMovement
    if m.MovementMode == SIN_MOVERSE and not Heridos.estado(cuerpo) then m:SetMovementMode(ANDANDO, 0) end
end

local function apagar(coche)
    coche.Mesh:SetCollisionResponseToChannel(CAMARA, BLOQUEAR)
    coche.Mesh:SetCollisionResponseToChannel(PEATON, BLOQUEAR)
    coche.VehicleMovementComponent:SetHandbrakeInput(true)
    coche.FuelComponent:StopSpendFuel()
    coche.FuelComponent.Vehicle, coche.VehicleHealthComponent.Vehicle = nil, nil
end

-- Al morir dentro, el juego solo lo hace en la PC del anfitrion.
local function callar(coche)
    U.intentar("callar el motor", function() coche.EngineSound:FadeOut(2.5, 0, 0) end)
    U.intentar("parar los relojes del coche", function()
        local k = U.buscar("/Script/Engine.Default__KismetSystemLibrary")
        k:K2_ClearTimer(coche, "VehicleSound")
        k:K2_ClearTimer(coche, "CheckWater")
    end)
end

local function quitarPanel(coche)
    local panel = coche.VehicleUI
    if U.valido(panel) and panel:IsInViewport() then panel:RemoveFromParent() end
end

local function echar(cuerpo, coche)
    mio = nil
    if not vivo(cuerpo) then return end
    local dentro = U.existe(coche) and cocheDe(cuerpo)
    if dentro and mismo(dentro, coche) then
        U.intentar("salir del coche", function() coche:Event_ExitVehicle() end)
        U.intentar("apagar el coche", function() apagar(coche) end)
    end
    quedarseFuera(cuerpo)
    levantar(cuerpo)
end

local function pedirBajar(mando, cuerpo)
    local p = cuerpo:K2_GetActorLocation()
    Correo.pedir(mando, "coche", string.format("bajar %.1f %.1f %.1f %.1f", p.X, p.Y, p.Z, cuerpo:K2_GetActorRotation().Yaw))
end

-- Anfitrion --------------------------------------------------------------------------------

local function fiarse(cuerpo, si)
    local m = cuerpo.CharacterMovement
    m.bIgnoreClientMovementErrorChecksAndCorrection = true
    m.bServerAcceptClientAuthoritativePosition = si
end

local function asientoLibre(coche, nombre)
    local ocupados = {}
    for quien, v in pairs(viajes) do
        if quien ~= nombre and mismo(v.coche, coche) then ocupados[v.asiento] = true end
    end
    for n = 1, ASIENTOS do
        if not ocupados[n] then return n end
    end
    return nil
end

local function reservar(cuerpo, mando, coche)
    local nombre = cuerpo:GetFullName()
    local asiento = asientoLibre(coche, nombre)
    if not asiento then
        cuenta.rechazos = cuenta.rechazos + 1
        return nil
    end
    viajes[nombre] = { cuerpo = cuerpo, mando = mando, coche = coche, asiento = asiento }
    if asiento == CONDUCTOR then -- el conductor anterior ya no manda
        for quien, g in pairs(guiados) do
            if mismo(g.coche, coche) then guiados[quien] = nil end
        end
    end
    cuenta.subidas = cuenta.subidas + 1
    return asiento
end

-- En esta PC la postura de un invitado solo avanza cuando llegan sus pasos, y al volante no manda
-- ninguno: se quedaba de pie, congelado. Mientras va en coche avanza sola.
local function posturaLibre(cuerpo, si)
    U.intentar("mover la postura", function()
        local malla = cuerpo.Mesh
        if malla.bOnlyAllowAutonomousTickPose == si then malla.bOnlyAllowAutonomousTickPose = not si end
    end)
end

-- sitio, giro: donde dice el invitado que se ha bajado. Sin ellos se queda donde este.
local function terminarViaje(nombre, sitio, giro)
    local v = viajes[nombre]
    viajes[nombre] = nil
    if not v or not U.existe(v.cuerpo) then return end
    local cuerpo = v.cuerpo
    if v.mando then
        if cocheDe(cuerpo) then cuerpo:K2_DetachFromActor(COMO_ESTA, COMO_ESTA, COMO_ESTA) end
        if vivo(cuerpo) then
            if sitio then
                cuerpo:K2_SetActorLocationAndRotation(sitio, { Pitch = 0, Yaw = giro, Roll = 0 }, false, {}, true)
            else
                derecho(cuerpo)
            end
            if U.deInvitado(cuerpo) then posturaLibre(cuerpo, false) end
            local m = cuerpo.CharacterMovement
            if m.MovementMode == SIN_MOVERSE and not Heridos.estado(cuerpo) then m:SetMovementMode(ANDANDO, 0) end
        end
        fiarse(cuerpo, true)
    end
    if vivo(cuerpo) then levantar(cuerpo) end
end

local function aparcar(nombre)
    local g = guiados[nombre]
    guiados[nombre] = nil
    if not g or not U.existe(g.coche) then return end
    local cero = { X = 0, Y = 0, Z = 0 }
    g.coche.Mesh:SetPhysicsLinearVelocity(cero, false, nada())
    g.coche.Mesh:SetPhysicsAngularVelocityInDegrees(cero, false, nada())
    g.coche.VehicleMovementComponent:SetHandbrakeInput(true)
end

-- El siguiente asiento libre, empezando por el volante. nil y el motivo si no puede.
local function mudar(nombre)
    local v = viajes[nombre]
    if not v or not U.existe(v.coche) then return nil end
    if v.asiento == CONDUCTOR and largo(v.coche.Mesh:GetPhysicsLinearVelocity(nada())) > PARADO then return nil, FRENA end
    local ocupados = { [v.asiento] = true }
    for quien, o in pairs(viajes) do
        if quien ~= nombre and mismo(o.coche, v.coche) then ocupados[o.asiento] = true end
    end
    local asiento = not ocupados[CONDUCTOR] and CONDUCTOR or nil
    for i = 1, ASIENTOS - 1 do
        local n = (v.asiento - 1 + i) % ASIENTOS + 1
        if not asiento and not ocupados[n] then asiento = n end
    end
    if not asiento then return nil, SIN_SITIO end
    if v.asiento == CONDUCTOR and v.mando then aparcar(v.mando:GetFullName()) end
    v.asiento = asiento
    if asiento == CONDUCTOR then
        for quien, g in pairs(guiados) do
            if mismo(g.coche, v.coche) then guiados[quien] = nil end
        end
    end
    return asiento
end

-- Sigue el camino que cuenta el invitado: su velocidad, y un poco mas o menos para ir a su sitio.
local function seguir(g)
    if not g.hora then return end
    local x, malla, edad = g.coche.VehicleMovementComponent, g.coche.Mesh, U.reloj() - g.hora
    x:SetHandbrakeInput(false)
    x:SetBrakeInput(0)
    x:SetThrottleInput(0)
    x:SetSteeringInput(g.giro)
    -- Con el anfitrion de pasajero, la copia exige mando y Unreal solo mira este estado: se quedaba con
    -- el freno de mano de cuando no conducia nadie, y las ruedas de atras arrastraban.
    if exigidos[g.coche:GetFullName()] then
        U.intentar("soltar el freno de la copia", function()
            local e = x.ReplicatedState
            e.HandbrakeInput, e.BrakeInput, e.ThrottleInput, e.SteeringInput = 0, 0, 0, g.giro
        end)
    end
    if edad > SIN_NOTICIAS_S then g.v, g.w = { X = 0, Y = 0, Z = 0 }, 0 end
    edad = math.min(edad, 0.3)
    local l, r, rapidez = g.coche:K2_GetActorLocation(), g.coche:K2_GetActorRotation(), largo(g.v)
    local meta = { X = g.p.X + g.v.X * edad, Y = g.p.Y + g.v.Y * edad, Z = g.p.Z + g.v.Z * edad }
    local e = { X = meta.X - l.X, Y = meta.Y - l.Y, Z = meta.Z - l.Z }
    local falta, girar = largo(e), angulo(g.r.Yaw + g.w * edad - r.Yaw)
    local ladeado = math.max(math.abs(angulo(g.r.Pitch - r.Pitch)), math.abs(angulo(g.r.Roll - r.Roll)))
    if falta > math.max(300, 0.5 * rapidez) or ladeado > 40 then
        cuenta.saltos = cuenta.saltos + 1
        g.coche:K2_SetActorLocationAndRotation(meta, { Pitch = g.r.Pitch, Yaw = angulo(g.r.Yaw + g.w * edad), Roll = g.r.Roll }, false, {}, true)
        malla:SetPhysicsLinearVelocity(g.v, false, nada())
        malla:SetPhysicsAngularVelocityInDegrees({ X = 0, Y = 0, Z = g.w }, false, nada())
        return
    end
    if rapidez < 5 and falta < 10 and math.abs(girar) < 2 then return end
    x:SetSleeping(false)
    local k = 4 * math.min(1, 250 / math.max(falta, 1)) -- llegar en 0,25 s, sin pasar de 1000 cm/s
    malla:SetPhysicsLinearVelocity({ X = g.v.X + e.X * k, Y = g.v.Y + e.Y * k, Z = g.v.Z + e.Z * k }, false, nada())
    local w = malla:GetPhysicsAngularVelocityInDegrees(nada())
    malla:SetPhysicsAngularVelocityInDegrees({ X = w.X, Y = w.Y, Z = g.w + limitar(girar * 4, 180) }, false, nada())
end

-- El mismo coche en esta PC: de su clase y el mas cercano a donde lo ve el invitado.
local function buscarCoche(clase, sitio)
    local mejor, menos = nil, LEJOS
    for nombre, c in pairs(coches) do
        if not U.existe(c) then
            coches[nombre] = nil
        elseif c:GetClass():GetFullName():match("[%w_]+$") == clase then
            local d = U.distancia(c:K2_GetActorLocation(), sitio)
            if d < menos then mejor, menos = c, d end
        end
    end
    return mejor
end

-- Los textos vienen de otra PC: cuantos numeros justos, y ninguno disparatado.
local function numeros(texto, cuantos)
    local lista = {}
    for t in texto:gmatch("%S+") do
        local n = tonumber(t)
        if not n or n ~= n or math.abs(n) > 1e7 then return nil end
        lista[#lista + 1] = n
    end
    return #lista == cuantos and lista or nil
end

local function xyz(n, i) return { X = n[i], Y = n[i + 1], Z = n[i + 2] } end
local function giros(n, i) return { Pitch = n[i], Yaw = n[i + 1], Roll = n[i + 2] } end

local pedidos = {}

local function darAsiento(mando, cuerpo, coche, asiento, cual)
    sentar(cuerpo, coche, asiento)
    posturaLibre(cuerpo, true)
    local gasolina, vida = enteros(coche)
    if asiento == CONDUCTOR then guiados[mando:GetFullName()] = { mando = mando, coche = coche, ultima = gasolina } end
    Correo.enviar(mando, { { MENSAJE, ASIENTO + asiento + 32 * (cual + 256 * (gasolina + 128 * vida)), coche } }, false, true)
end

function pedidos.subir(mando, texto)
    local cual, clase, resto = texto:match("^(%d%d?%d?) ([%w_]+) (.+)$")
    local n, cuerpo = resto and numeros(resto, 3), mando:K2_GetPawn()
    cual = tonumber(cual)
    if not n or cual > NUMEROS or not U.deInvitado(cuerpo) or not vivo(cuerpo) then return end
    local coche = buscarCoche(clase, xyz(n, 1))
    local herido = Heridos.estado(cuerpo)
    local asiento = coche and not herido and reservar(cuerpo, mando, coche)
    if not asiento then
        local porque = herido and HERIDO or coche and LLENO or NO_EXISTE
        return Correo.enviar(mando, { { MENSAJE, porque + 32 * cual } }, false, true)
    end
    fiarse(cuerpo, false) -- desde aqui lo mueve el coche, no lo que diga su PC
    darAsiento(mando, cuerpo, coche, asiento, cual)
end

function pedidos.cambiar(mando, texto)
    local cual, cuerpo = tonumber(texto:match("^%d%d?%d?$")), mando:K2_GetPawn()
    if not cual or cual > NUMEROS or not U.deInvitado(cuerpo) or not vivo(cuerpo) or Heridos.estado(cuerpo) then return end
    local nombre = cuerpo:GetFullName()
    local asiento, porque = mudar(nombre)
    if asiento then return darAsiento(mando, cuerpo, viajes[nombre].coche, asiento, cual) end
    if porque then Correo.enviar(mando, { { MENSAJE, porque + 32 * cual } }, false, true) end
end

function pedidos.atasco(_, texto) U.log("Coche de un invitado: %s", (texto:sub(1, 300):gsub("%c", " "))) end

local function enviarEstado(mando, coche)
    local gasolina, vida = enteros(coche)
    Correo.enviar(mando, { { MENSAJE, ESTADO + 32 * 256 * (gasolina + 128 * vida), coche } }, false, true)
end

-- Alguien lo ha llenado, reparado o golpeado: que lo sepa el invitado que lo conduce.
local function decirEstado(coche)
    for _, g in pairs(guiados) do
        local nombre = coche:GetFullName()
        if mismo(g.coche, coche) and not avisando[nombre] then
            avisando[nombre] = true
            Ganchos.despues(ESTADO_MS, "contar como esta el coche", function()
                avisando[nombre] = nil
                if U.existe(g.mando) and U.existe(coche) then enviarEstado(g.mando, coche) end
            end)
        end
    end
end

-- Se resta lo que ha gastado, sin copiar lo que le queda: otro puede haber echado un bidon.
local function gastada(g, p)
    if p < 0 or not U.existe(g.coche) then return end
    local f, gasto = g.coche.FuelComponent, (g.ultima or p) - p
    g.ultima = p
    if gasto > 0 then ponerGasolina(g.coche, math.max(0, porciento(f.CurrentFuel, f.MaxFuel) - gasto)) end
end

function pedidos.mueve(mando, texto)
    local g, n = guiados[mando:GetFullName()], numeros(texto, 12)
    -- Sin gasolina, aun no ha recibido la respuesta: puede estar hablando de otro coche igual.
    if not g or not n or n[12] < 0 then return end
    gastada(g, n[12])
    g.p, g.r, g.v, g.w, g.giro, g.hora = xyz(n, 1), giros(n, 4), xyz(n, 7), n[10], limitar(n[11], 1), U.reloj()
end

function pedidos.fin(mando, texto)
    local nombre = mando:GetFullName()
    local g, n = guiados[nombre], numeros(texto, 7)
    if not g then return end
    if n and n[7] >= 0 and U.existe(g.coche) then
        gastada(g, n[7])
        local p, r, l, a = xyz(n, 1), giros(n, 4), g.coche:K2_GetActorLocation(), g.coche:K2_GetActorRotation()
        local girado = math.max(math.abs(angulo(r.Pitch - a.Pitch)), math.abs(angulo(r.Yaw - a.Yaw)), math.abs(angulo(r.Roll - a.Roll)))
        if U.distancia(p, l) > 15 or girado > 3 then g.coche:K2_SetActorLocationAndRotation(p, r, false, {}, true) end
    end
    aparcar(nombre)
end

function pedidos.bajar(mando, texto)
    local cuerpo, n = mando:K2_GetPawn(), numeros(texto, 4)
    if not U.deInvitado(cuerpo) then return end
    terminarViaje(cuerpo:GetFullName(), n and xyz(n, 1), n and n[4])
end

local function cocheDelTexto(texto)
    local clase, resto = texto:match("^([%w_]+) (.+)$")
    local n = resto and numeros(resto, 3)
    return n and buscarCoche(clase, xyz(n, 1)) or nil
end

-- Su bidon o sus herramientas ya se han gastado: aqui se llena o se repara el coche de todos.
local function arreglar(texto, como)
    local coche = cocheDelTexto(texto)
    if not coche then return end
    como(coche)
    decirEstado(coche)
    cuenta.llenados = cuenta.llenados + 1
end

function pedidos.estado(mando, texto)
    local coche = cocheDelTexto(texto)
    if coche then enviarEstado(mando, coche) end
end

function pedidos.llenar(_, texto)
    arreglar(texto, function(coche)
        local f = coche.FuelComponent
        ponerGasolina(coche, math.min(100, porciento(f.CurrentFuel, f.MaxFuel) + 50))
    end)
end

function pedidos.reparar(_, texto)
    arreglar(texto, function(coche)
        local s = coche.VehicleHealthComponent
        ponerVida(coche, math.min(100, porciento(s.CurrentHealth, s.MaxHealth) + 50))
        coche:VehicleEngineFX(false) -- el humo
    end)
end

-- En la PC del invitado el juego cree que no lleva dinero, y el coche solo existiria alli: cobra y
-- lo crea el anfitrion.
function pedidos.comprar(mando, texto)
    local ruta, precio = texto:match("^(/Game/[%w_/]+%.[%w_]+_C) (%d+)$")
    precio = tonumber(precio)
    local nombre, ahora = mando:GetFullName(), U.reloj()
    if not ruta or precio < 1 or precio > PRECIO_MAXIMO or ahora - (compras[nombre] or -COMPRAS_S) < COMPRAS_S then return end
    local clase, base = U.buscar(ruta), U.buscar(Vehiculos.CLASE)
    if not clase then
        LoadAsset(ruta:match("^[^.]+"))
        clase = U.buscar(ruta)
    end
    local sitio = FindFirstOf("BP_VehicleTraderSpawner_C")
    if not clase or not base or not clase:IsChildOf(base) or not U.valido(sitio) then return end
    compras[nombre] = ahora
    local pagado = Inventario.cobrar(mando, DINERO, precio)
    if pagado then
        sitio:SpawnVehicle(clase)
        cuenta.compras = cuenta.compras + 1
    end
    Correo.enviar(mando, { { MENSAJE, pagado and COMPRADO or SIN_COMPRA } }, false, true)
end

-- Avisos del juego -------------------------------------------------------------------------

-- El primer asiento que se ve libre en esta PC: un instante en el de otro basta para que vuele.
local function asientoQueSeVe(coche, cuerpo)
    local ocupados = {}
    for _, c in ipairs(Vehiculos.cuerpos()) do
        local suyo = not mismo(c, cuerpo) and cocheDe(c)
        if suyo and mismo(suyo, coche) then
            local l = c.CapsuleComponent.RelativeLocation
            for n = 1, ASIENTOS do
                local s = sitioDe(coche, n)
                if math.abs(l.X - s.X) < 5 and math.abs(l.Y - s.Y) < 5 then ocupados[n] = true end
            end
        end
    end
    for n = 1, ASIENTOS do
        if not ocupados[n] then return n end
    end
    return ASIENTOS
end

local function noPuede(cuerpo, coche, porque)
    U.aviso(porque)
    Ganchos.despues(MARGEN_MS, "bajar del coche", function()
        if not mio then echar(cuerpo, coche) end
    end)
end

local function intentarSubir(modo, coche)
    local mando, cuerpo = propios(coche)
    if not cuerpo or not vivo(cuerpo) then return end
    local dentro = cocheDe(cuerpo)
    if not dentro or not mismo(dentro, coche) then return end
    -- Con una de estas marcas el juego deja la subida a medias: sentado, pero sin poder bajar.
    for _, z in ipairs(ZONAS) do coche[z] = false end
    if mio and mismo(mio.coche, coche) then mio.asiento = CONDUCTOR end -- pulso dos veces: el juego lo ha vuelto a sentar ahi
    if Heridos.estado(cuerpo) then
        if mio then dejarVolante(mio, modo == "invitado" and mando or nil) end
        mio = nil
        sentar(cuerpo, coche, ASIENTOS)
        return noPuede(cuerpo, coche, "Estás herido: no puedes subir.")
    end
    if modo == "anfitrion" then
        local asiento = reservar(cuerpo, nil, coche)
        if asiento then return ocuparAsiento(modo, cuerpo, coche, asiento) end
        mio = nil
        sentar(cuerpo, coche, ASIENTOS)
        return noPuede(cuerpo, coche, "El coche está lleno.")
    end
    -- El coche de antes se cierra primero: si no, el anfitrion cerraria este.
    acabarDespedida(mando)
    if mio and not mismo(mio.coche, coche) then
        dejarVolante(mio, mando)
        mio = nil
    end
    numero = numero % NUMEROS + 1
    Correo.pedir(mando, "coche", string.format("subir %d %s", numero, cualEs(coche)))
    ocuparAsiento(modo, cuerpo, coche, asientoQueSeVe(coche, cuerpo))
    mio.numero = numero
end

-- El juego aun esta dentro de la funcion de bajar: se espera a que termine.
local function alBajar(modo, coche)
    Ganchos.fuera("bajar del coche", function()
        local v = mio
        if not v or not U.existe(coche) or not mismo(v.coche, coche) then return end
        mio = nil
        local mando, cuerpo = propios(coche)
        if modo == "anfitrion" then return terminarViaje(v.cuerpo:GetFullName()) end
        if cuerpo then pedirBajar(mando, cuerpo) end
        if v.guia then despedida, v.quedan = v, DESPEDIDA_MS end
    end)
end

-- Con dos coches iguales juntos, el anfitrion puede haber elegido el otro: se baja de este y sube
-- a aquel como lo haria el jugador, para que el juego lo prepare entero.
local function cambiarDeCoche(mando, cuerpo, viejo, nuevo)
    dejarVolante(mio)
    mio = nil
    Ganchos.despues(MARGEN_MS, "cambiar de coche", function()
        if mio or not vivo(cuerpo) then return end
        local dentro = cocheDe(cuerpo)
        if dentro and U.existe(viejo) and U.existe(nuevo) and mismo(dentro, nuevo) then
            sentar(cuerpo, viejo, ASIENTOS) -- Unreal ya lo ha pasado al nuevo: vuelve para bajar entero
            dentro = viejo
        end
        local sigue = dentro and mismo(dentro, viejo)
        echar(cuerpo, viejo)
        if sigue and U.existe(nuevo) and U.reloj() - cambio > CAMBIO_S then
            cambio = U.reloj()
            nuevo:Interact_GetInVehicle()
        elseif U.existe(mando) then
            pedirBajar(mando, cuerpo)
        end
    end)
end

local MOTIVOS = {
    [LLENO] = "El coche está lleno.",
    [NO_EXISTE] = "Ese coche no existe en la partida del anfitrión.",
    [HERIDO] = "Estás herido: no puedes subir.",
}

local NO_CAMBIA = {
    [SIN_SITIO] = "No hay otro asiento libre.",
    [FRENA] = "Frena antes de cambiar de asiento.",
}

local function otroReloj(coche) -- si se habia vaciado esta parado; dos gastarian el doble
    coche.FuelComponent:StopSpendFuel()
    coche.FuelComponent:StartFuelSpend()
end

-- Al subir por la puerta, el juego lo sienta al volante y prepara el coche. Al cambiar de asiento no.
local function prepararVolante(coche, asiento)
    local x = coche.VehicleMovementComponent
    x:SetThrottleInput(0)
    x:SetSteeringInput(0)
    x:SetBrakeInput(0)
    x:SetHandbrakeInput(asiento ~= CONDUCTOR)
    if asiento == CONDUCTOR then otroReloj(coche) else coche.FuelComponent:StopSpendFuel() end
end

-- La suya va siempre un poco por debajo: solo cambia si alguien ha echado un bidon.
local function recibirEstado(coche, gasolina, vida)
    ponerVida(coche, vida)
    local conduzco = mio and mio.asiento == CONDUCTOR and mismo(mio.coche, coche)
    if not conduzco then return ponerGasolina(coche, gasolina) end
    local f = coche.FuelComponent
    if gasolina <= porciento(f.CurrentFuel, f.MaxFuel) + 2 then return end
    ponerGasolina(coche, gasolina)
    otroReloj(coche)
end

-- Invitado: el anfitrion le da su asiento, o no puede subir.
function Vehiculos.alMensaje(valor, coche, mando)
    if valor == COMPRADO then return U.aviso("Coche comprado: está donde el vendedor.") end
    if valor == SIN_COMPRA then return U.aviso("No llevas dinero suficiente para ese coche.") end
    local que, resto = valor % 32, math.floor(valor / 32)
    local estado = math.floor(resto / 256)
    local gasolina, vida = estado % 128, math.floor(estado / 128)
    if que == ESTADO then
        if U.valido(coche) then recibirEstado(coche, gasolina, vida) end
        return
    end
    if not mio or resto % 256 ~= mio.numero then return end
    if NO_CAMBIA[que] then return U.aviso(NO_CAMBIA[que]) end -- sigue donde estaba
    local cuerpo = mio.cuerpo
    if MOTIVOS[que] then
        local viejo = mio.coche
        dejarVolante(mio)
        mio = nil
        return noPuede(cuerpo, viejo, MOTIVOS[que])
    end
    local asiento = que - ASIENTO
    if asiento < 1 or asiento > ASIENTOS or not vivo(cuerpo) then return end
    if coche and not mismo(coche, mio.coche) then return cambiarDeCoche(mando, cuerpo, mio.coche, coche) end
    U.intentar("gasolina y vida del coche", function()
        mio.gasolina = true -- lo primero: sin esto su coche no se moveria para nadie
        ponerGasolina(mio.coche, gasolina)
        ponerVida(mio.coche, vida)
        if asiento == CONDUCTOR then otroReloj(mio.coche) end
    end)
    local cambia = mio.pidio ~= nil
    ocuparAsiento("invitado", cuerpo, mio.coche, asiento, cambia)
    if cambia then prepararVolante(mio.coche, asiento) end
end

-- La tecla de cambiar de asiento. Decide el anfitrion: dos a la vez no pueden acabar en el mismo.
function Vehiculos.cambiarAsiento(modo, mando, cuerpo)
    if modo == "solo" or not mio or not cuerpo or not vivo(cuerpo) or Heridos.estado(cuerpo) then return end
    if not U.existe(mio.coche) or mio.ms < MARGEN_MS or mando.bShowMouseCursor == true then return end
    if U.reloj() - (mio.pidio or -ENTRE_CAMBIOS_S) < ENTRE_CAMBIOS_S then return end
    if modo == "invitado" and not mio.gasolina then return end -- aun no le han contestado a la subida
    mio.pidio = U.reloj()
    if modo == "anfitrion" then
        local asiento, porque = mudar(cuerpo:GetFullName())
        if not asiento then return porque and U.aviso(NO_CAMBIA[porque]) end
        ocuparAsiento(modo, cuerpo, mio.coche, asiento, true)
        return prepararVolante(mio.coche, asiento)
    end
    numero = numero % NUMEROS + 1
    mio.numero = numero
    Correo.pedir(mando, "coche", "cambiar " .. numero)
end

function Vehiculos.alNacer(coche, _, _, modo)
    if modo == "anfitrion" then
        coches[coche:GetFullName()] = coche
    elseif coche:HasAuthority() then
        -- Creado por esta PC y no por el anfitrion: nadie mas lo ve.
        Ganchos.fuera("quitar coche fantasma", function()
            if U.existe(coche) then coche:K2_DestroyActor() end
            cuenta.fantasmas = cuenta.fantasmas + 1
        end)
    else
        coche["CanThisTowVehicles?"] = false -- el enganche solo existiria en esta PC
    end
end

function Vehiculos.enganchar()
    for _, modo in ipairs({ "anfitrion", "invitado" }) do
        Ganchos.poner(modo, Vehiculos.CLASE, "Interact_GetInVehicle", function(coche) intentarSubir(modo, coche) end)
        Ganchos.poner(modo, Vehiculos.CLASE, "Event_ExitVehicle", function(coche) alBajar(modo, coche) end)
    end
    Ganchos.poner("invitado", BOTON_COMPRAR, PULSADO, function(boton)
        local precio = boton.Price:ToString():gsub("%D", "") -- lleva separador de miles
        if not U.valido(boton.Vehicle) or precio == "" then return end
        Correo.pedir((propios(boton)), "coche", "comprar " .. U.ruta(boton.Vehicle) .. " " .. precio)
    end)
    -- El juego llama a estas dos justo despues de gastar el bidon o las herramientas.
    Ganchos.poner("invitado", Vehiculos.CLASE, "UseGasCan", function(coche)
        if Inventario.acabaDeGastar(BIDON) then Correo.pedir((propios(coche)), "coche", "llenar " .. cualEs(coche)) end
    end)
    Ganchos.poner("invitado", Vehiculos.CLASE, "VehicleEngineFX", function(coche)
        if Inventario.acabaDeGastar(HERRAMIENTAS) then Correo.pedir((propios(coche)), "coche", "reparar " .. cualEs(coche)) end
    end)
    -- Al mirarlo, antes de elegir: el juego decide con la copia si hace falta el bidon.
    Ganchos.poner("invitado", Vehiculos.CLASE, "OnBeginInteract", function(coche)
        if mio or U.reloj() - mirado < MIRAR_S then return end
        mirado = U.reloj()
        Correo.pedir((propios(coche)), "coche", "estado " .. cualEs(coche))
    end)
    -- La segunda tambien avisa de los golpes. Se espera un poco: la vida cambia despues.
    Ganchos.poner("anfitrion", Vehiculos.CLASE, "UseGasCan", decirEstado)
    Ganchos.poner("anfitrion", Vehiculos.CLASE, "VehicleEngineFX", decirEstado)
    Correo.atender("coche", function(mando, texto)
        local cual, resto = texto:match("^(%a+) (.+)$")
        if cual and pedidos[cual] then pedidos[cual](mando, resto) end
    end)
end

-- Revision ---------------------------------------------------------------------------------

-- Para quien no lo mueve, el cuerpo de otro jugador es un estorbo que empuja al coche.
local function dejarDeChocar(cuerpo, coche)
    local capsula = cuerpo.CapsuleComponent
    local canales = { CUERPO_FISICO, VEHICULO }
    if coche then canales[3] = coche.Mesh:GetCollisionObjectType() end
    for _, c in ipairs(canales) do
        if capsula:GetCollisionResponseToChannel(c) ~= IGNORAR then capsula:SetCollisionResponseToChannel(c, IGNORAR) end
    end
end

local function posturaDe(cuerpo, buscada)
    local actual = cuerpo:GetCurrentMontage()
    return U.valido(actual) and actual:GetFullName() == buscada:GetFullName()
end

-- Los demas: que su copia sepa que va sentada (si no, apoya los pies en el suelo) y no estorbe.
local function revisarOtros(modo, propio)
    local ocupados, p = {}, modo == "invitado" and postura() or nil
    for _, c in ipairs(Vehiculos.cuerpos()) do
        if not (propio and mismo(c, propio)) then
            U.intentar("revisar a un companero", function()
                local coche, nombre = vivo(c) and cocheDe(c) or nil, c:GetFullName()
                dejarDeChocar(c, coche)
                if coche then
                    ocupados[coche:GetFullName()] = coche
                    if c["InVehicle?"] ~= true then c["InVehicle?"] = true end
                    marcados[nombre] = true
                    -- El aviso de sentarse se puede perder, y quien llega tarde no lo ha recibido.
                    if p and not posturaDe(c, p) then c:PlayAnimMontage(p, 1, nada()) end
                elseif marcados[nombre] then
                    c["InVehicle?"] = false
                    marcados[nombre] = nil
                    if p and posturaDe(c, p) then c:StopAnimMontage(p) end
                end
            end)
        end
    end
    return ocupados
end

local function revisarCopias(modo, ocupados)
    local miCoche = mio and U.existe(mio.coche) and mio.coche or nil
    local llevo = miCoche and mio.asiento == CONDUCTOR and miCoche:GetFullName()
    local quieren = {}
    if modo == "invitado" then
        for nombre, c in pairs(ocupados) do quieren[nombre] = c end
        if miCoche then quieren[miCoche:GetFullName()] = miCoche end
    elseif miCoche and llevaConductor(miCoche) then
        quieren[miCoche:GetFullName()] = miCoche
    end
    if llevo then quieren[llevo] = nil end
    for _, c in pairs(quieren) do exigir(c, true) end
    for nombre, e in pairs(exigidos) do
        if not U.existe(e.coche) then exigidos[nombre] = nil
        elseif not quieren[nombre] then exigir(e.coche, false) end
    end
end

-- El juego solo pinta las barras al subir: en el invitado, sus componentes no conocen el coche.
local function pintarPanel(coche)
    local panel, f, s = coche.VehicleUI, coche.FuelComponent, coche.VehicleHealthComponent
    if not U.valido(panel) then return end
    panel:UpdateFuel(f.CurrentFuel, f.MaxFuel)
    panel:UpdateHealth(s.CurrentHealth, s.MaxHealth)
end

-- Lo que deberia haber hecho el juego con el personaje de esta PC, por si algo se quedo a medias.
local function revisarPropio(modo, cuerpo)
    if not cuerpo or not vivo(cuerpo) then return end
    local coche, marcado = cocheDe(cuerpo), cuerpo["InVehicle?"] == true
    if mio then
        raros = 0
        mio.ms = mio.ms + LENTA_MS
        if mio.ms < MARGEN_MS then return end
        local v, m = cuerpo.VehicleDrivingComponent, cuerpo.CharacterMovement
        -- Al morir o reaparecer otro, el juego vuelve a poner a andar al anfitrion y lo descoloca.
        if not coche or not mismo(coche, mio.coche) or m.MovementMode ~= SIN_MOVERSE then sentar(cuerpo, mio.coche, mio.asiento) end
        if not marcado then cuerpo["InVehicle?"] = true end
        if not U.valido(v.Vehicle) then v.Vehicle = mio.coche end -- sin esto no podria bajar
        U.intentar("pintar el panel del coche", function() pintarPanel(mio.coche) end)
        return
    end
    raros = (coche or marcado) and raros + 1 or 0
    if raros * LENTA_MS < 2 * MARGEN_MS then return end
    raros = 0
    cuenta.rescates = cuenta.rescates + 1
    if coche and marcado then return intentarSubir(modo, coche) end
    U.log("Un personaje se había quedado a medio subir a un coche: se le saca.")
    if coche then
        cuerpo:K2_DetachFromActor(COMO_ESTA, COMO_ESTA, COMO_ESTA)
        U.intentar("ponerlo junto al coche", function()
            cuerpo:K2_SetActorLocationAndRotation(coche.Mesh:GetSocketLocation(FName("DriverSide")),
                { Pitch = 0, Yaw = coche:K2_GetActorRotation().Yaw, Roll = 0 }, false, {}, true)
        end)
    end
    quedarseFuera(cuerpo)
    levantar(cuerpo)
end

-- Muerto dentro, o el coche ha desaparecido. Bajar como siempre moveria al personaje nuevo.
local function revisarFinal(modo, mando, cuerpo)
    if not mio then return end
    local muerto, sinCoche = not vivo(mio.cuerpo), not U.existe(mio.coche)
    if not muerto and not sinCoche then return end
    local v = mio
    mio = nil
    dejarVolante(v, modo == "invitado" and mando or nil)
    if modo == "anfitrion" and U.valido(v.cuerpo) then terminarViaje(v.cuerpo:GetFullName()) end
    if not sinCoche then
        U.intentar("quitar el panel del coche", function() quitarPanel(v.coche) end)
        U.intentar("apagar el coche", function() apagar(v.coche) end)
        if modo == "invitado" then callar(v.coche) end
    elseif cuerpo and vivo(cuerpo) and mismo(cuerpo, v.cuerpo) then
        quedarseFuera(cuerpo)
        levantar(cuerpo)
        if modo == "invitado" then pedirBajar(mando, cuerpo) end
    end
end

local function revisarViajes()
    for nombre, v in pairs(viajes) do
        local seFue = v.mando and not U.existe(v.mando)
        if not vivo(v.cuerpo) or not U.existe(v.coche) or seFue then
            U.intentar("terminar viaje", function() terminarViaje(nombre) end)
        elseif v.mando then
            U.intentar("sujetar al viajero", function()
                local coche = cocheDe(v.cuerpo)
                local suelto = v.cuerpo.CharacterMovement.MovementMode ~= SIN_MOVERSE
                if not coche or not mismo(coche, v.coche) or suelto then sentar(v.cuerpo, v.coche, v.asiento) end
                posturaLibre(v.cuerpo, true)
            end)
        end
    end
    for nombre, g in pairs(guiados) do
        local cuerpo = U.existe(g.mando) and g.mando:K2_GetPawn()
        local v = U.valido(cuerpo) and viajes[cuerpo:GetFullName()]
        local conduce = v and v.asiento == CONDUCTOR and mismo(v.coche, g.coche)
        if not U.existe(g.coche) then
            guiados[nombre] = nil
        elseif not conduce and U.reloj() - (g.hora or 0) > OLVIDAR_S then
            U.intentar("aparcar", function() aparcar(nombre) end)
        end
    end
end

-- Los avisos de sentarse y levantarse se pueden perder, y quien llega tarde no los ha recibido.
local dePie = {}
local function revisarPosturas()
    local p = postura()
    if not p then return end
    local antes = dePie
    dePie = {}
    for _, c in ipairs(Vehiculos.cuerpos()) do
        if vivo(c) then
            local nombre, sentado = c:GetFullName(), posturaDe(c, p)
            if viajes[nombre] and not sentado then
                c:Svr_Montage(p, 1, true)
            elseif not viajes[nombre] and sentado then
                if antes[nombre] then levantar(c) else dePie[nombre] = true end
            end
        end
    end
end

-- Sin nadie al volante se queda frenado, aunque un pasajero toque las teclas.
local function frenarSinConductor()
    for _, v in pairs(viajes) do
        if U.existe(v.coche) and not llevaConductor(v.coche) then
            v.coche.VehicleMovementComponent:SetThrottleInput(0)
            v.coche.VehicleMovementComponent:SetHandbrakeInput(true)
        end
    end
end

-- mando, cuerpo: los de esta PC; cuerpo es nil si no tiene.
function Vehiculos.revisar(modo, mando, cuerpo)
    if modo == "solo" or not mando then return end
    U.intentar("final del viaje", function() revisarFinal(modo, mando, cuerpo) end)
    if modo == "anfitrion" then
        for _, g in pairs(guiados) do
            if U.existe(g.coche) then U.intentar("seguir al coche", function() seguir(g) end) end
        end
        U.intentar("frenar", frenarSinConductor)
    else
        U.intentar("contar el coche", function()
            if mio and mio.guia then
                -- Unreal lo duerme al medio segundo de estar parado, y sin un mando que lo posea
                -- el gas no lo despierta.
                mio.coche.VehicleMovementComponent:SetSleeping(false)
                contar(mando, mio)
            end
            if not despedida then return end
            despedida.quedan = despedida.quedan - Vehiculos.REVISION_MS
            if despedida.quedan <= 0 or not U.existe(despedida.coche) then return acabarDespedida(mando) end
            contar(mando, despedida)
        end)
        U.intentar("vigilar el coche", function() if mio and mio.guia then vigilarAtasco(mando, mio) end end)
    end
    lentaMs = lentaMs + Vehiculos.REVISION_MS
    if lentaMs < LENTA_MS then return end
    lentaMs = 0
    if modo == "anfitrion" then U.intentar("revisar viajes", revisarViajes) end
    U.intentar("revisar mi viaje", function() revisarPropio(modo, cuerpo) end)
    U.intentar("revisar las copias", function() revisarCopias(modo, revisarOtros(modo, cuerpo)) end)
    posturaMs = posturaMs + LENTA_MS
    if posturaMs < POSTURA_MS then return end
    posturaMs = 0
    if modo == "anfitrion" then U.intentar("revisar posturas", revisarPosturas) end
end

-- En la PC del anfitrion: ese invitado va en un coche, y es el coche quien lo mueve.
function Vehiculos.enCoche(cuerpo) return viajes[cuerpo:GetFullName()] ~= nil end

function Vehiculos.resumen()
    local n = 0
    for _ in pairs(coches) do n = n + 1 end
    return string.format("coches: %d, %d subidas, %d sin sitio, %d saltos, %d comprados, %d llenados o reparados (anfitrion); %d fantasmas quitados (invitado); %d rescates",
        n, cuenta.subidas, cuenta.rechazos, cuenta.saltos, cuenta.compras, cuenta.llenados, cuenta.fantasmas, cuenta.rescates)
end

return Vehiculos
