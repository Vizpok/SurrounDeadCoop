-- Personajes iguales en todas las PCs: cuerpo, ropa, piel, pelo y barba.
--
-- El juego anuncia la ropa una sola vez, al ponersela: quien entra despues no se entera. Y
-- la cara la lee cada PC de su propia partida guardada, asi que cada uno pinta a los demas
-- con la suya. Aqui el anfitrion cuenta a los invitados como ve el a cada personaje. Lo
-- repite cada pocos segundos: al alejarse y volver, Unreal crea el personaje de nuevo.
local U = require("util")
local Correo = require("correo")

local Red = {}
Red.REVISION_MS = 500

-- Tipos de mensaje; del 1 al 5 son de los zombis. JUGADOR va siempre antes que sus piezas.
local JUGADOR, PIEZA, VACIA, TINTE = 6, 7, 8, 9
local REPETIR_PRIMERAS_MS, PRIMERAS_VECES = 5000, 3 -- por si algo se pierde al principio
local REPETIR_MS = 20000
local REPONER_REVISIONES = 2 -- lo que se espera antes de corregir un cambio hecho por el juego

-- El numero que viaja es la posicion en esta lista. El orden no se puede cambiar.
local PIEZAS = {
    "Torso", "Arms", "Biceps", "Hands", "Legs", "LowerThighs", "LowerLegs", "Feet", "Head",
    "Clothing_Torso", "Clothing_Legs", "Clothing_Feet", "Clothing_Gloves", "Clothing_Armor",
    "HairMesh", "EyebrowsMesh", "BeardMesh", "Mouth", "Accessory1", "Accessory2", "Accessory3",
}
local PRIMERA_FIJA = 15 -- desde HairMesh son mallas fijas; antes, mallas con huesos
local CABEZA = 9

local enviados  -- anfitrion: [invitado .. personaje] = { firma, espera, veces }
local vistos    -- invitado:  [nombre] = { actor, piezas = { [i] = { malla, material } }, distinto }
local elegido   -- invitado:  la ficha del ultimo JUGADOR
local cuenta

function Red.reiniciar()
    enviados, vistos, elegido = {}, {}, nil
    cuenta = { enviados = 0, recibidos = 0, repuestos = 0 }
end
Red.reiniciar()

local function mismo(a, b)
    if not U.valido(a) or not U.valido(b) then return U.valido(a) == U.valido(b) end
    return a:GetAddress() == b:GetAddress()
end

local function mallaDe(actor, i)
    local c = actor[PIEZAS[i]]
    local m
    if i >= PRIMERA_FIJA then m = c.StaticMesh else m = c:GetSkinnedAsset() end
    return U.valido(m) and m or nil
end

-- Una copia de material hecha en memoria no existe en la otra PC; el original, si.
local function materialDe(actor, i)
    local m = actor[PIEZAS[i]]:GetMaterial(0)
    for _ = 1, 4 do
        if not U.valido(m) then return nil end
        if not m:GetClass():GetFullName():find("MaterialInstanceDynamic", 1, true) then return m end
        m = m.Parent
    end
    return nil
end

-- Anfitrion -------------------------------------------------------------------

local function mirar(actor)
    local d = { hombre = actor["IsPlayerMale?"] == true, piezas = {} }
    local firma = { tostring(d.hombre) }
    for i = 1, #PIEZAS do
        local malla = mallaDe(actor, i)
        local material = malla and materialDe(actor, i)
        d.piezas[i] = { malla = malla, material = material }
        firma[#firma + 1] = (malla and malla:GetAddress() or 0) .. ":" .. (material and material:GetAddress() or 0)
    end
    d.firma = table.concat(firma, " ")
    return d
end

local function enviar(mando, actor, d)
    local grupo = { { JUGADOR, d.hombre and 1 or 0, actor } }
    for i, p in ipairs(d.piezas) do
        grupo[#grupo + 1] = p.malla and { PIEZA, i, p.malla } or { VACIA, i }
        if p.material then grupo[#grupo + 1] = { TINTE, i, p.material } end
    end
    if Correo.enviar(mando, grupo) then cuenta.enviados = cuenta.enviados + 1 end
end

-- Como mucho un personaje a un invitado por revision: son unos 40 mensajes seguidos.
local function revisarAnfitrion(invitados, cuerpos)
    local mejor
    for _, actor in ipairs(cuerpos) do
        U.intentar("mirar personaje", function()
            local d = mirar(actor)
            for _, g in ipairs(invitados) do
                local clave = g.mando:GetFullName() .. " " .. actor:GetFullName()
                local e = enviados[clave] or { espera = 0 }
                enviados[clave] = e
                e.espera = e.espera - Red.REVISION_MS
                -- Un cambio de ropa pasa delante de las repeticiones.
                local prisa = e.firma ~= d.firma and -1e9 or e.espera
                if prisa <= 0 and (not mejor or prisa + e.espera < mejor.orden) then
                    mejor = { orden = prisa + e.espera, e = e, d = d, mando = g.mando, actor = actor }
                end
            end
        end)
    end
    if not mejor then return end
    local e = mejor.e
    e.veces = e.firma == mejor.d.firma and e.veces + 1 or 1
    e.firma, e.espera = mejor.d.firma, e.veces <= PRIMERAS_VECES and REPETIR_PRIMERAS_MS or REPETIR_MS
    U.intentar("enviar personaje", function() enviar(mejor.mando, mejor.actor, mejor.d) end)
end

-- Invitado --------------------------------------------------------------------

-- true si habia algo que cambiar.
local function ponerMalla(actor, i, malla)
    if mismo(mallaDe(actor, i), malla) then return false end
    local c = actor[PIEZAS[i]]
    if i >= PRIMERA_FIJA then c:SetStaticMesh(malla) else c:SetSkinnedAssetAndUpdate(malla, false) end
    return true
end

local function ponerMaterial(actor, i, material)
    if i == CABEZA then actor.SkinColor = material end -- el juego lo usa al quitar una prenda
    if mismo(materialDe(actor, i), material) then return false end
    actor[PIEZAS[i]]:SetMaterial(0, material)
    return true
end

local recibir = {}

recibir[JUGADOR] = function(hombre, actor)
    elegido = nil
    if not actor or actor:HasAuthority() then return end -- aun no existe aqui: habra otro envio
    local nombre = actor:GetFullName()
    vistos[nombre] = vistos[nombre] or { piezas = {} }
    elegido = vistos[nombre]
    elegido.actor, elegido.distinto = actor, 0
    actor["IsPlayerMale?"] = hombre == 1
    cuenta.recibidos = cuenta.recibidos + 1
end

local function conPieza(accion)
    return function(i, objeto)
        if elegido and PIEZAS[i] and U.valido(elegido.actor) then accion(elegido, i, objeto) end
    end
end

recibir[PIEZA] = conPieza(function(r, i, malla)
    if not malla then return end -- esta PC no ha podido cargarla
    r.piezas[i] = { malla = malla }
    U.intentar("vestir", function() ponerMalla(r.actor, i, malla) end)
end)

recibir[VACIA] = conPieza(function(r, i)
    r.piezas[i] = {}
    U.intentar("desvestir", function() ponerMalla(r.actor, i, nil) end)
end)

recibir[TINTE] = conPieza(function(r, i, material)
    if not material or not r.piezas[i] then return end
    r.piezas[i].material = material
    U.intentar("tenir", function() ponerMaterial(r.actor, i, material) end)
end)

-- El juego puede deshacer lo recibido al procesar por su cuenta una prenda. Se espera un
-- poco antes de reponerlo: si el cambio es bueno, el anfitrion lo confirmara antes.
local function revisarInvitado()
    for nombre, r in pairs(vistos) do
        if not U.valido(r.actor) then
            vistos[nombre] = nil
        else
            U.intentar("reponer aspecto", function()
                local distinto = false
                for i, p in pairs(r.piezas) do
                    distinto = distinto or not mismo(mallaDe(r.actor, i), p.malla)
                        or (p.material ~= nil and not mismo(materialDe(r.actor, i), p.material))
                end
                r.distinto = distinto and r.distinto + 1 or 0
                if r.distinto < REPONER_REVISIONES then return end
                r.distinto = 0
                for i, p in pairs(r.piezas) do
                    ponerMalla(r.actor, i, p.malla)
                    if p.material then ponerMaterial(r.actor, i, p.material) end
                end
                cuenta.repuestos = cuenta.repuestos + 1
            end)
        end
    end
end

-- invitados: { mando, sitio } con personaje. cuerpos: los personajes de todos, tambien el propio.
function Red.revisar(invitados, cuerpos)
    if #invitados > 0 then revisarAnfitrion(invitados, cuerpos) end
    revisarInvitado()
end

function Red.engancharMensajes() Correo.recibir(recibir) end

function Red.resumen()
    return string.format("personajes: %d aspectos enviados (anfitrion); %d recibidos, %d repuestos (invitado)",
        cuenta.enviados, cuenta.recibidos, cuenta.repuestos)
end

return Red
