-- Lo que el invitado gana, gasta y repara.
--
-- La lista de objetos de verdad (MainJigContainers) solo existe en la PC del anfitrion; el
-- invitado ve una copia dibujada en su ventana. Las funciones del juego que dan, gastan o
-- reparan miran esa lista en la PC donde corren: en la del invitado no encuentran nada y no
-- avisan. Aqui el invitado se lo pide al anfitrion, que lo comprueba y lo hace de verdad.
local U = require("util")
local Correo = require("correo")
local Ganchos = require("ganchos")

local Inventario = {}

local COMPONENTE = "/Game/JigSInventory/Jigsaw/Components/BP_JigComponent.BP_JigComponent_C"
local OBJETO = "/Game/JigSInventory/Jigsaw/Data/DataAsset/JigsawItem_DataAsset.JigsawItem_DataAsset_C"
local ARMA = "/Game/Inventory/Items/Pickups/Weapons/Melee/BP_MeleePickup.BP_MeleePickup_C"
local MUEBLE = "/Game/Blueprints/BuildingSystem/Actors/Buildable_MASTER.Buildable_MASTER_C"
local VENTANA_GANZUA = "/Game/UI/Lockpick/LockpickUI.LockpickUI_C"
local MATERIALES = "/Game/Inventory/Items/DataAssets/CraftingMaterials/Resources/"
local MADERA, PIEDRA = MATERIALES .. "DA_WoodenLog.DA_WoodenLog", MATERIALES .. "DA_Rock.DA_Rock"
local CON_TARJETA = { "/Game/Blueprints/Other/Doors/BP_KeycardDoor.BP_KeycardDoor_C", "/Game/Blueprints/Other/Doors/BP_HangarDoor.BP_HangarDoor_C" }
local TARJETAS = "/Game/Inventory/Items/DataAssets/Keycards/"
local UNIVERSAL = TARJETAS .. "DA_AllAccessKeycard.DA_AllAccessKeycard"
local GANZUA = "/Game/Inventory/Items/DataAssets/Other/DA_Lockpick.DA_Lockpick"

local CHATARRA = MATERIALES .. "DA_ScrapMetal.DA_ScrapMetal"

local ESPERA_PREMIO_MS = 100     -- lo que se tarda en saber si salio de un arbol o una roca
local MISMO_GOLPE_S = 0.05       -- la roca da la piedra dentro del propio golpe
local TRAS_TALAR_S = 1           -- el arbol da la madera 0,2 s despues del ultimo golpe
local COBRO_REPETIDO_S = 3
local MISMA_CAPTURA_S = 1        -- el juego puede avisar dos veces del mismo pez
local TARJETA_S = 3
local ESPERA_MUEBLE_MS = 2000
local GANZUAS_S = 0.5
local MAXIMO_GASTO = 10
local PREMIOS, PREMIOS_S = 30, 5 -- como mucho, por invitado

local cuenta
local ultimoSoltado   -- { actor, hora }: lo ultimo que esta PC dejo en el suelo
local ultimoPropio    -- { da, cuantos, hora, suelto }: lo ultimo que entro en la mochila del anfitrion
local talado          -- { cuerpo, hora }: invitado que acaba de tirar un arbol
local premios         -- en el invitado, premios por pedir; se borran los de arboles y rocas
local sinMaderaHasta
local cobrados        -- { cuerpo, da, hora }: lo que el juego ya cobro a un invitado
local cobrando        -- el cobro en curso es del mod
local pedidos         -- [mando] = { horas de sus ultimos premios }
local ganzuas
local ultimaPesca
local tarjeta         -- { da, habia, hora }: la de la puerta que acaba de usar el invitado

function Inventario.reiniciar()
    cuenta = { premios = 0, gastos = 0, reparados = 0, recursos = 0, rechazos = 0 }
    ultimoSoltado, ultimoPropio, talado, ganzuas, tarjeta = nil, nil, nil, nil, nil
    premios, cobrados, pedidos = {}, {}, {}
    sinMaderaHasta, cobrando, ultimaPesca = 0, false, -1e9
end
Inventario.reiniciar()

-- Cuantos lleva en la ventana de su mochila; 0 si no llega a "minimo". El segundo parametro va
-- vacio y nuevo cada vez: con una lista dentro, UE4SS se descoloca y puede cerrar el juego.
local function contarEnVentana(componente, da, minimo)
    local r, h = {}, {}
    componente:FindJigItemByDA(da, {}, true, false, minimo, r, h)
    return r.Result == true and U.valido(h.Found) and h.Found.ItemCount or 0
end

local function esCero(id) return id.A == 0 and id.B == 0 and id.C == 0 and id.D == 0 end
local function copiaDe(id) return { A = id.A, B = id.B, C = id.C, D = id.D } end

-- Da el objeto de verdad: el juego avisa al dueno y, si no le cabe, lo suelta a sus pies.
local function entregar(cuerpo, da, cuantos)
    if not U.existe(cuerpo) or not U.valido(da) then return end
    cuerpo.BP_JigMultiplayer:AddNewItemSomewhere(da, cuantos, nil, 1, true, FName("None"), {}, {}, {}, {})
    ultimoSoltado = nil -- si no cabia, lo suelto es suyo y se queda
end

local function entregarFuera(cuerpo, da, cuantos)
    Ganchos.fuera("dar objeto a un invitado", function() entregar(cuerpo, da, cuantos) end)
end

local function tomarSuelto()
    local s = ultimoSoltado
    ultimoSoltado = nil
    return s and U.reloj() - s.hora <= MISMO_GOLPE_S and U.existe(s.actor) and s.actor or nil
end

local function alSoltar(_, _, _, actor)
    ultimoSoltado = { actor = actor:get(), hora = U.reloj() }
end

-- Objeto que nombra un invitado. El texto viene de otra PC: solo valen objetos del juego.
local function objetoDe(ruta)
    if not ruta:match("^/Game/[%w_/]+%.[%w_]+$") then return nil end
    local da, clase = U.buscar(ruta), U.buscar(OBJETO)
    if not da then
        LoadAsset(ruta:match("^[^.]+"))
        da = U.buscar(ruta)
    end
    return da and clase and da:IsA(clase) and da or nil
end
Inventario.objetoDe = objetoDe

local function mochilaDe(mando)
    local cuerpo = mando:K2_GetPawn()
    return U.deInvitado(cuerpo) and cuerpo.BP_JigMultiplayer or nil, cuerpo
end

-- Con un pez en el anzuelo, el premio sale en las dos PCs, y en cada una con otro pez.
local function pescando(cuerpo) return cuerpo.FishingComponent["AbleToCatchFish?"] == true end

-- Premios en la PC del invitado --------------------------------------------------------

-- El juego deja dibujado en la mochila un hueco "pendiente" que nadie va a confirmar.
local function quitarPendiente(componente, da)
    local lista, nombre = componente.PendingRequests, da:GetFullName()
    for i = #lista, 1, -1 do
        local hueco = lista[i]
        if U.valido(hueco) and U.valido(hueco.JigDataAsset) and hueco.JigDataAsset:GetFullName() == nombre then
            componente:RemoveRequestByUID(copiaDe(hueco.ItemUniqueID), true, {})
            return
        end
    end
end

local function premioDelInvitado(componente, _, objeto, cuantos, _, anadido, sinSitio, uid)
    local suelto, cuerpo = tomarSuelto(), componente:GetOwner()
    if not esCero(uid:get()) or sinSitio:get() == true or not U.esMio(cuerpo) then return end
    local da, n = objeto:get(), cuantos:get()
    if suelto then suelto:K2_DestroyActor() end -- una copia que solo existe en esta PC
    if anadido:get() ~= true then
        U.intentar("quitar hueco pendiente", function() quitarPendiente(componente, da) end)
    end
    if pescando(cuerpo) then
        if U.reloj() - ultimaPesca < MISMA_CAPTURA_S then return end
        ultimaPesca = U.reloj()
    end
    local ruta = U.ruta(da)
    if ruta == MADERA and U.reloj() < sinMaderaHasta then return end
    local premio = { ruta = ruta, hora = U.reloj() }
    premios[#premios + 1] = premio
    Ganchos.despues(ESPERA_PREMIO_MS, "pedir premio", function()
        for i = #premios, 1, -1 do
            if premios[i] == premio then table.remove(premios, i) end
        end
        if premio.anulado or not U.existe(cuerpo) or not U.valido(cuerpo.Controller) then return end
        Correo.pedir(cuerpo.Controller, "premio", ruta .. " " .. n)
    end)
end

-- Los golpes se repiten en todas las PCs, y en cada una el juego da el material a quien la usa,
-- golpee quien golpee. En las de los invitados no cuenta: la madera y la piedra las da el
-- anfitrion, y la chatarra de un cubo de basura solo la pide quien lo ha roto.
local function anular(ruta)
    for _, p in ipairs(premios) do
        if p.ruta == ruta and U.reloj() - p.hora <= MISMO_GOLPE_S then p.anulado = true end
    end
end

local function alPedirPremio(mando, texto)
    local ruta, n = texto:match("^(%S+) (%d+)$")
    n = tonumber(n)
    local quien, ahora = mando:GetFullName(), U.reloj()
    local horas = pedidos[quien] or {}
    pedidos[quien] = horas
    while horas[1] and ahora - horas[1] > PREMIOS_S do table.remove(horas, 1) end
    local mochila, cuerpo = mochilaDe(mando)
    local da = ruta and mochila and #horas < PREMIOS and objetoDe(ruta)
    if not da or n < 1 or n > math.max(1, da.MaxStack) then
        cuenta.rechazos = cuenta.rechazos + 1
        return
    end
    horas[#horas + 1] = ahora
    entregar(cuerpo, da, n)
    cuenta.premios = cuenta.premios + 1
end

local function golpeALaBasura(arma)
    local cuerpo = arma:GetOwner()
    if U.esPersonaje(cuerpo) and not U.esMio(cuerpo) then anular(CHATARRA) end
end

-- Premios en la PC del anfitrion -------------------------------------------------------

local function premioDelAnfitrion(componente, _, objeto, cuantos, soltar, _, _, uid)
    local suelto, cuerpo = tomarSuelto(), componente:GetOwner()
    local da, n = objeto:get(), cuantos:get()
    if U.deInvitado(cuerpo) then
        -- Un pozo, por ejemplo: el juego busca hueco en la ventana del invitado, que aqui no
        -- existe, y lo deja caer a los pies del anfitrion.
        if soltar:get() ~= true or not esCero(uid:get()) then return end
        if suelto then suelto:K2_DestroyActor() end
        if pescando(cuerpo) then return end -- lo pide su PC, que es la que ve el tiron
        entregarFuera(cuerpo, da, n)
    elseif U.esMio(cuerpo) then
        ultimoPropio = { da = da, cuantos = n, hora = U.reloj(), suelto = suelto }
        if talado and U.ruta(da) == MADERA then
            if U.reloj() - talado.hora <= TRAS_TALAR_S then
                entregarFuera(talado.cuerpo, da, n)
                cuenta.recursos = cuenta.recursos + 1
            end
            talado = nil
        end
    end
end

local function golpeAlArbol(arma, arbol)
    local cuerpo, o = arma:GetOwner(), arbol:get()
    if not U.deInvitado(cuerpo) or not U.valido(o) then return end
    local quedan = o.MaxHits
    if type(quedan) == "number" and quedan <= 0 then talado = { cuerpo = cuerpo, hora = U.reloj() } end
end

local function golpeALaRoca(arma)
    local u, cuerpo = ultimoPropio, arma:GetOwner()
    if not u or not U.deInvitado(cuerpo) or U.reloj() - u.hora > MISMO_GOLPE_S then return end
    if U.ruta(u.da) ~= PIEDRA then return end
    ultimoPropio = nil
    entregarFuera(cuerpo, u.da, u.cuantos)
    cuenta.recursos = cuenta.recursos + 1
end

-- El mueble que recoge un invitado acaba en la mochila del anfitrion. Primero se le quita a
-- el y solo entonces se da: al reves podria duplicarse.
local function muebleRecogido(mueble)
    local u, cuerpo = ultimoPropio, mueble.CurrentActor
    if not u or not U.deInvitado(cuerpo) or U.reloj() - u.hora > MISMO_GOLPE_S then return end
    if not U.valido(mueble.PickupDataAsset) or U.ruta(mueble.PickupDataAsset) ~= U.ruta(u.da) then return end
    ultimoPropio = nil
    if u.suelto then
        u.suelto:K2_DestroyActor()
        entregarFuera(cuerpo, u.da, u.cuantos)
        return
    end
    local anfitrion = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerCharacter(mueble, 0)
    Ganchos.despues(ESPERA_MUEBLE_MS, "pasar mueble al invitado", function()
        if not U.existe(anfitrion) or not U.existe(cuerpo) then return end
        local r = {}
        anfitrion.BP_JigMultiplayer:ServerFindThenConsumeByItemID(u.da, u.cuantos, r)
        if r.Result == true then entregar(cuerpo, u.da, u.cuantos) end
    end)
end

-- Gastos ---------------------------------------------------------------------------------

-- En estas puertas cobra el anfitrion, y su aviso llega antes que el de abrir: con una sola
-- tarjeta, el invitado ya no la tenia cuando su PC se la pedia. Se mira al pulsar.
local function alPasarTarjeta(puerta)
    local cuerpo = U.buscar("/Script/Engine.Default__GameplayStatics"):GetPlayerCharacter(puerta, 0)
    if not U.esMio(cuerpo) or not U.valido(puerta.Keycard) then return end
    tarjeta = { da = U.ruta(puerta.Keycard), hora = U.reloj(),
        habia = contarEnVentana(cuerpo.BP_JigMultiplayer, puerta.Keycard, 1) > 0 }
end

local ultimo -- invitado: lo ultimo que ha gastado de verdad
local function gastoDelInvitado(componente, objeto, cuantos, resultado)
    local cuerpo = componente:GetOwner()
    if resultado:get() == true or not U.esMio(cuerpo) or not U.valido(cuerpo.Controller) then return end
    local da, n = objeto:get(), cuantos:get()
    if not U.valido(da) then return end
    local t = tarjeta
    if t and t.da == U.ruta(da) and U.reloj() - t.hora <= TARJETA_S then
        tarjeta = nil
        if t.habia then resultado:set(true) end
        return
    end
    if contarEnVentana(componente, da, n) == 0 then return end
    resultado:set(true)
    ultimo = { da = U.ruta(da), hora = U.reloj() }
    Correo.pedir(cuerpo.Controller, "consumir", U.ruta(da) .. " " .. n)
end

-- El juego busca la tarjeta universal en la ventana de la mochila, y la de un invitado no existe
-- en la PC del anfitrion: aqui se mira en la lista de verdad. Abre sin gastarse.
-- corta: nombre del objeto sin su carpeta. Cada gasto se cuenta una sola vez.
function Inventario.acabaDeGastar(corta)
    local u = ultimo
    if not u or u.da:match("[%w_]+$") ~= corta then return false end
    ultimo = nil
    return U.reloj() - u.hora <= 1
end

local function llevaUniversal(componente)
    local da, r = U.buscar(UNIVERSAL), {}
    if not da then return false end
    componente:GetTotalCountOfItem(da, r)
    return (r.TotalCount or 0) >= 1
end

-- Algunas puertas corren en todas las PCs: el anfitrion ya cobra y el invitado lo pide otra vez.
local function gastoEnElAnfitrion(componente, objeto, _, resultado)
    local cuerpo = componente:GetOwner()
    if cobrando or not U.deInvitado(cuerpo) or not U.valido(objeto:get()) then return end
    local ruta = U.ruta(objeto:get())
    if resultado:get() == true then
        cobrados[#cobrados + 1] = { cuerpo = cuerpo:GetFullName(), da = ruta, hora = U.reloj() }
    elseif ruta:sub(1, #TARJETAS) == TARJETAS and llevaUniversal(componente) then
        resultado:set(true)
    end
end

local function alPedirGasto(mando, texto)
    local ruta, n = texto:match("^(%S+) (%d+)$")
    n = tonumber(n)
    local mochila, cuerpo = mochilaDe(mando)
    local da = ruta and mochila and n >= 1 and n <= MAXIMO_GASTO and objetoDe(ruta)
    if not da then
        cuenta.rechazos = cuenta.rechazos + 1
        return
    end
    local ahora, quien, yaCobrado = U.reloj(), cuerpo:GetFullName(), false
    for i = #cobrados, 1, -1 do
        local c = cobrados[i]
        if ahora - c.hora > COBRO_REPETIDO_S then
            table.remove(cobrados, i)
        elseif not yaCobrado and c.cuerpo == quien and c.da == ruta then
            yaCobrado = true
            table.remove(cobrados, i)
        end
    end
    if yaCobrado then return end
    cobrando = true
    U.intentar("gastar objeto de un invitado", function() mochila:ServerFindThenConsumeByItemID(da, n, {}) end)
    cobrando = false
    cuenta.gastos = cuenta.gastos + 1
end

-- Anfitrion: true si ha pagado todo. El juego solo cobra de un monton cada vez.
local MONTON = 5000
function Inventario.cobrar(mando, ruta, cuanto)
    local mochila, r = mochilaDe(mando), {}
    local da = mochila and objetoDe(ruta)
    if not da then return false end
    mochila:GetTotalCountOfItem(da, r)
    if (r.TotalCount or 0) < cuanto then return false end
    local falta, n = cuanto, math.min(cuanto, MONTON)
    cobrando = true
    U.intentar("cobrar a un invitado", function()
        while falta > 0 and n > 0 do
            local pago = {}
            mochila:ServerFindThenConsumeByItemID(da, n, pago)
            if pago.Result == true then falta = falta - n; n = math.min(falta, n) else n = math.floor(n / 2) end
        end
    end)
    cobrando = false
    return falta == 0
end

-- Reparar --------------------------------------------------------------------------------

local function reparacionDelInvitado(componente, uid, nueva, hecho)
    local cuerpo, id = componente:GetOwner(), copiaDe(uid:get())
    if hecho:get() == true or esCero(id) or not U.esMio(cuerpo) or not U.valido(cuerpo.Controller) then return end
    local d = nueva:get()
    local x, y = d.X, d.Y
    componente:ClientFunc_UpdateDurability(id, { X = x, Y = y }) -- lo que ve en su ventana, ya
    hecho:set(true)
    Correo.pedir(cuerpo.Controller, "reparar",
        string.format("%d %d %d %d %.3f %.3f", id.A, id.B, id.C, id.D, x, y))
end

local function alPedirReparacion(mando, texto)
    local a, b, c, d, x, y = texto:match("^(%-?%d+) (%-?%d+) (%-?%d+) (%-?%d+) ([%d.]+) ([%d.]+)$")
    x, y = tonumber(x), tonumber(y)
    local mochila = mochilaDe(mando)
    if not mochila or not x or not y or x > y then
        cuenta.rechazos = cuenta.rechazos + 1
        return
    end
    local id = { A = math.tointeger(tonumber(a)), B = math.tointeger(tonumber(b)),
                 C = math.tointeger(tonumber(c)), D = math.tointeger(tonumber(d)) }
    mochila:ServerFunc_UpdateDurabilityByUID(id, { X = x, Y = y }, {})
    cuenta.reparados = cuenta.reparados + 1
end

-- La ventana de la ganzua cuenta en la lista vacia; en la mochila dibujada si estan.
local function contarGanzuas(ventana, cuantas)
    if cuantas:get() ~= 0 then return end
    if not ganzuas or U.reloj() - ganzuas.hora > GANZUAS_S then
        ganzuas = { hora = U.reloj(), cuantas = 0 }
        local da = U.buscar(GANZUA)
        if not da or not U.valido(ventana.JigRef) then return end
        ganzuas.cuantas = contarEnVentana(ventana.JigRef, da, 1)
    end
    if ganzuas.cuantas > 0 then cuantas:set(ganzuas.cuantas) end
end

function Inventario.enganchar()
    for _, modo in ipairs({ "invitado", "anfitrion" }) do
        Ganchos.poner(modo, U.PERSONAJE, "JigMP_OnRequestDropItem", alSoltar)
    end
    Ganchos.poner("invitado", COMPONENTE, "JigTryAddItemSomewhere", premioDelInvitado)
    Ganchos.poner("anfitrion", COMPONENTE, "JigTryAddItemSomewhere", premioDelAnfitrion)
    Ganchos.poner("invitado", ARMA, "HitFoliageTree", function() sinMaderaHasta = U.reloj() + TRAS_TALAR_S end)
    Ganchos.poner("invitado", ARMA, "HitFoliageRock", function() anular(PIEDRA) end)
    Ganchos.poner("invitado", ARMA, "HitTrashObject", golpeALaBasura)
    Ganchos.poner("anfitrion", ARMA, "HitFoliageTree", golpeAlArbol)
    Ganchos.poner("anfitrion", ARMA, "HitFoliageRock", golpeALaRoca)
    Ganchos.poner("anfitrion", MUEBLE, "Svr_Spawn", muebleRecogido)
    Ganchos.poner("invitado", COMPONENTE, "ServerFindThenConsumeByItemID", gastoDelInvitado)
    Ganchos.poner("anfitrion", COMPONENTE, "ServerFindThenConsumeByItemID", gastoEnElAnfitrion)
    for _, clase in ipairs(CON_TARJETA) do
        Ganchos.poner("invitado", clase, "OnExecuteInteract", alPasarTarjeta)
    end
    Ganchos.poner("invitado", COMPONENTE, "ServerFunc_UpdateDurabilityByUID", reparacionDelInvitado)
    Ganchos.poner("invitado", VENTANA_GANZUA, "GetLockpickAmount", contarGanzuas)
    Correo.atender("premio", alPedirPremio)
    Correo.atender("consumir", alPedirGasto)
    Correo.atender("reparar", alPedirReparacion)
end

function Inventario.resumen()
    return string.format("inventario de los invitados: %d premios, %d gastos, %d reparaciones, %d maderas o piedras, %d peticiones rechazadas",
        cuenta.premios, cuenta.gastos, cuenta.reparados, cuenta.recursos, cuenta.rechazos)
end

return Inventario
