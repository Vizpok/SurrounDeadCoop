-- Armas, granadas, linterna y vision nocturna de los invitados.
--
-- El juego busca los datos del arma en la ventana de inventario del jugador 0, que en la PC del
-- anfitrion es siempre el: el dano, el alcance y el retroceso del invitado salian del arma del
-- anfitrion, o de ninguna. Y lo que se gasta (pila, granadas) lo busca en una lista que en la
-- PC del invitado esta vacia.
local U = require("util")
local Correo = require("correo")
local Ganchos = require("ganchos")

local Combate = {}

local FUEGO = "/Game/Inventory/Items/Pickups/Weapons/Firearms/BP_FirearmPickup.BP_FirearmPickup_C"
local CUERPO_A_CUERPO = "/Game/Inventory/Items/Pickups/Weapons/Melee/BP_MeleePickup.BP_MeleePickup_C"
local PILA = "/Game/Blueprints/Components/BatteryComponent.BatteryComponent_C"
local AYUDANTE = "/Game/JigSInventory/Jigsaw/Components/BP_JigHelperComp.BP_JigHelperComp_C"

-- Nombres de los campos en el juego.
local ACTOR, RANURA = "Actor_5_6FDDEF454801C671BE34D7B2377175C5", "Slot_4_8843E80049E14A7C56C7E89EF659AAEC"
local DATOS, NOMBRE = "Stats_26_C770972746930CB80CC49AB7A6D19359", "STAT_NAME_13_8D9D8D5D48A145FB1BAD6E98C69D0A10"
local MENOR, MAYOR = "MinValue_6_4B4822A7420F784740B6A58155973EE6", "MaxValue_8_04A5809A498E900862BCCA9A6E412BD7"
local EQUIPADAS = {
    ["Jig.PlayerSlot.PrimaryWeapon"]   = "EquippedPrimary_43_71FDAE8F453FE0DADB6317949C57DDCF",
    ["Jig.PlayerSlot.SecondaryWeapon"] = "EquippedSecondary_44_06F9E8664A16E6584B9772A436A872B0",
    ["Jig.PlayerSlot.SidearmWeapon"]   = "EquippedSidearm_45_DBAF50604B799AD8D36966B58FC8D116",
}
local MANO = "EquippedMelee_48_0C451F654720DD3648581EA9DB6E85D0"

local GRANADAS = { -- lo que viaja es la posicion en esta lista
    { clase = "/Game/Blueprints/Throwables/BP_Throwable_Frag", evento = "Frag" },
    { clase = "/Game/Blueprints/Throwables/BP_Throwable_PipeBomb", evento = "PipeBomb" },
}
local TRAS_LANZAR_MS = 50 -- el juego le da impulso justo despues de encenderla
local LANZAR_LEJOS, LANZAR_RAPIDO, ENTRE_GRANADAS_S = 400, 3500, 0.8
local SIEMPRE, ESCALA = 1, 1 -- crearla aunque choque con algo; tamano normal

local cuenta, lanzadas

function Combate.reiniciar()
    cuenta = { datos = 0, sinDatos = 0, pilas = 0, granadas = 0 }
    lanzadas = {} -- [mando] = cuando lanzo la ultima
end
Combate.reiniciar()

-- Datos del arma ----------------------------------------------------------------

local function buscarDato(lista, etiqueta)
    for i = 1, #lista do
        if lista[i][NOMBRE].TagName:ToString() == etiqueta then return lista[i] end
    end
    return nil
end

-- Lo que el inventario del invitado sabe de su arma; si falta, lo de fabrica.
local function datosDe(arma, equipada, etiqueta)
    local dato
    if equipada then
        U.intentar("datos del arma equipada", function() dato = buscarDato(equipada[DATOS], etiqueta) end)
    end
    if dato then return dato end
    U.intentar("datos de fabrica del arma", function()
        dato = buscarDato(arma.BP_JigPickupComponent.ItemDataAsset.ItemStats, etiqueta)
    end)
    return dato
end

local function ranuraDe(ayudante, arma)
    local lista, nombre = ayudante.RepActorsData, arma:GetFullName()
    for i = 1, #lista do
        local a = lista[i][ACTOR]
        if U.valido(a) and a:GetFullName() == nombre then return lista[i][RANURA].TagName:ToString() end
    end
    return nil
end

local function contestar(dato, hallado, uno, otro, campoUno, campoOtro)
    hallado:set(dato ~= nil)
    uno:set(dato and dato[campoUno] or 1)
    otro:set(dato and dato[campoOtro] or 1)
    local cual = dato and "datos" or "sinDatos"
    cuenta[cual] = cuenta[cual] + 1
end

local function datoDeFuego(arma, etiqueta, hallado, minimo, maximo)
    local cuerpo = arma:GetOwner()
    if not U.deInvitado(cuerpo) then return end
    local ayudante = cuerpo.BP_JigHelperComp
    local campo = EQUIPADAS[ranuraDe(ayudante, arma) or ""]
    local equipada = campo and ayudante.ServerEquippedItems[campo]
    -- El juego devuelve aqui el menor y el mayor cambiados, y cuenta con ello.
    contestar(datosDe(arma, equipada, etiqueta:get().TagName:ToString()), hallado, minimo, maximo, MAYOR, MENOR)
end

local function datoCuerpoACuerpo(arma, etiqueta, hallado, minimo, maximo)
    local cuerpo = arma:GetOwner()
    if not U.deInvitado(cuerpo) then return end
    local equipada = cuerpo.BP_JigHelperComp.ServerEquippedItems[MANO]
    contestar(datosDe(arma, equipada, etiqueta:get().TagName:ToString()), hallado, minimo, maximo, MENOR, MAYOR)
end

-- Pilas ---------------------------------------------------------------------------

-- En la PC del invitado la lista esta vacia: ninguna luz se encendia, ni la suya ni la de los
-- demas. Se da por buena, y quien lleva la cuenta de verdad es el anfitrion.
local function pilaLlena(componente, hay, cuanto)
    if hay:get() == true or not U.esPersonaje(componente:get():GetOwner()) then return end
    hay:set(true)
    cuanto:set(100)
    cuenta.pilas = cuenta.pilas + 1
end

-- El anfitrion no enciende una linterna sin pila, pero tampoco se lo dice al invitado.
local function apagarSinPila(componente, hay)
    local cuerpo = componente:get():GetOwner()
    if hay:get() == true or not U.deInvitado(cuerpo) or cuerpo["FlashlightOn?"] ~= true then return end
    Ganchos.fuera("apagar linterna sin pila", function()
        if U.existe(cuerpo) then cuerpo:MC_Flashlight(false) end
    end)
end

-- Granadas ------------------------------------------------------------------------

-- El juego gasta el objeto "que lleva puesto", pero el invitado no sabe cual es: pedia gastar
-- uno sin nombre y las granadas no se acababan nunca. En su inventario si esta.
local function granadaEquipada(ayudante, ranura, uid)
    if ranura:get().TagName:ToString() ~= "Jig.PlayerSlot.Throwable" then return end
    local g, cuerpo = uid:get(), ayudante:GetOwner()
    if g.A ~= 0 or g.B ~= 0 or g.C ~= 0 or g.D ~= 0 or not U.esMio(cuerpo) then return end
    local caja, puesto, espera = {}, {}, {}
    cuerpo.BP_JigMultiplayer.InventoryWidgetRef:GetJSIContainerByPlayerSlots(ranura:get(), caja, puesto, espera)
    if not U.valido(puesto.EquippedItem) then return end
    local id = puesto.EquippedItem.ItemUniqueID
    uid:set({ A = id.A, B = id.B, C = id.C, D = id.D })
end

-- La granada solo existe en la PC de quien la lanza, y alli no puede hacer dano. El invitado
-- cuenta de donde sale y con que fuerza, y el anfitrion lanza una igual, que si lo hace.
local function alEncender(numero, granada)
    Ganchos.despues(TRAS_LANZAR_MS, "contar la granada", function()
        if not U.existe(granada) then return end
        local mando = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerController(granada, 0)
        if not U.valido(mando) or not U.esMio(mando:K2_GetPawn()) then return end
        local p, v = granada:K2_GetActorLocation(), granada.Capsule:GetPhysicsLinearVelocity(FName("None"))
        Correo.pedir(mando, "lanzar", string.format("%d %.0f %.0f %.0f %.0f %.0f %.0f", numero, p.X, p.Y, p.Z, v.X, v.Y, v.Z))
    end)
end

local function alPedirGranada(mando, texto)
    local n = {}
    for t in texto:gmatch("%-?%d+") do n[#n + 1] = tonumber(t) end
    local tipo = #n == 7 and GRANADAS[n[1]]
    local cuerpo = mando:K2_GetPawn()
    if not tipo or not U.deInvitado(cuerpo) or cuerpo["PlayerDead?"] == true then return end
    local sitio, impulso = { X = n[2], Y = n[3], Z = n[4] }, { X = n[5], Y = n[6], Z = n[7] }
    local quien, ahora = mando:GetFullName(), U.reloj()
    if ahora - (lanzadas[quien] or -1e9) < ENTRE_GRANADAS_S then return end
    if U.distancia(sitio, cuerpo:K2_GetActorLocation()) > LANZAR_LEJOS then return end
    if U.distancia(impulso, { X = 0, Y = 0, Z = 0 }) > LANZAR_RAPIDO then return end
    lanzadas[quien] = ahora
    local ruta = tipo.clase .. "." .. tipo.clase:match("[^/]+$") .. "_C"
    if not U.buscar(ruta) then LoadAsset(tipo.clase) end
    local gs = U.buscar("/Script/Engine.Default__GameplayStatics")
    local donde = { Translation = sitio, Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local g = gs:BeginDeferredActorSpawnFromClass(mando, U.buscar(ruta), donde, SIEMPRE, nil, ESCALA)
    if not U.valido(g) then return end
    g = gs:FinishSpawningActor(g, donde, ESCALA)
    g.Capsule:SetPhysicsLinearVelocity(impulso, false, FName("None"))
    g[tipo.evento](g)
    cuenta.granadas = cuenta.granadas + 1
end

function Combate.enganchar()
    Ganchos.poner("anfitrion", FUEGO, "FindStat", datoDeFuego)
    Ganchos.poner("anfitrion", CUERPO_A_CUERPO, "FindStat", datoCuerpoACuerpo)
    Ganchos.poner("invitado", PILA, "CheckBatteryLevel", function(_, comp, _, hay, cuanto) pilaLlena(comp, hay, cuanto) end)
    Ganchos.poner("invitado", PILA, "UseBattery", function(_, comp, _, _, cuanto, hay) pilaLlena(comp, hay, cuanto) end)
    Ganchos.poner("anfitrion", PILA, "CheckBatteryLevel", function(_, comp, _, hay) apagarSinPila(comp, hay) end)
    Ganchos.poner("invitado", U.PERSONAJE, "NightVisionBatteryCheck", function(cuerpo, hay)
        if hay:get() ~= true and U.esMio(cuerpo) then hay:set(true) end
    end)
    Ganchos.poner("invitado", AYUDANTE, "GetEquipmentUID", granadaEquipada)
    for i, g in ipairs(GRANADAS) do
        Ganchos.poner("invitado", g.clase .. "." .. g.clase:match("[^/]+$") .. "_C", g.evento,
            function(granada) alEncender(i, granada) end)
    end
    Correo.atender("lanzar", alPedirGranada)
end

function Combate.resumen()
    return string.format("combate: %d datos de armas de invitados, %d sin dato, %d granadas suyas (anfitrion); %d pilas dadas por buenas (invitado)",
        cuenta.datos, cuenta.sinDatos, cuenta.granadas, cuenta.pilas)
end

return Combate
