-- Que lo que cada jugador lleva puesto (mochila, armas) no le estorbe en la PC del invitado.
--
-- Al equipar un objeto, el juego le quita el choque solo en la PC del anfitrion. En la del
-- invitado seguia siendo solido: quien llevaba mochila chocaba con ella a cada paso.
local U = require("util")

local Equipo = {}
Equipo.REVISION_MS = 250

local ACTOR = "Actor_5_6FDDEF454801C671BE34D7B2377175C5" -- nombre del campo en el juego

local puestos -- [nombre] = objeto al que se le ha quitado el choque
local cuenta

function Equipo.reiniciar()
    puestos = {}
    cuenta = { quitados = 0, devueltos = 0, colgados = 0 }
end
Equipo.reiniciar()

-- Si en esta PC tenia fisica propia, al equiparlo se queda flotando donde estaba.
local function colgar(objeto)
    if U.valido(objeto:GetAttachParentActor()) then return end
    if not U.valido(objeto.AttachmentReplication.AttachParent) then return end -- aun no ha llegado
    objeto.RootComponent:SetSimulatePhysics(false)
    objeto:OnRep_AttachmentReplication()
    cuenta.colgados = cuenta.colgados + 1
end

local function quitarChoque(objeto, ahora)
    local nombre = objeto:GetFullName()
    ahora[nombre] = objeto
    if puestos[nombre] then return end
    objeto:SetActorEnableCollision(false)
    cuenta.quitados = cuenta.quitados + 1
end

-- El objeto y lo que lleve montado (mira, cargador...), que son objetos aparte.
local function tratar(objeto, ahora)
    if not U.existe(objeto) then return end
    quitarChoque(objeto, ahora)
    colgar(objeto)
    local piezas = objeto.RootComponent.AttachChildren
    for i = 1, #piezas do
        local dueno = U.valido(piezas[i]) and piezas[i]:GetOwner()
        if U.existe(dueno) and dueno:GetFullName() ~= objeto:GetFullName() then quitarChoque(dueno, ahora) end
    end
end

-- Solo en el invitado. cuerpos: los personajes de todos: la mochila de otro tambien estorba.
function Equipo.revisar(cuerpos)
    local ahora = {}
    for _, cuerpo in ipairs(cuerpos) do
        U.intentar("revisar equipo", function()
            local lista = cuerpo.BP_JigHelperComp.RepActorsData
            for i = 1, #lista do
                U.intentar("quitar el choque", function() tratar(lista[i][ACTOR], ahora) end)
            end
        end)
    end
    for nombre, objeto in pairs(puestos) do
        if not ahora[nombre] and U.existe(objeto) then -- lo ha soltado: vuelve a ser solido
            U.intentar("devolver el choque", function() objeto:SetActorEnableCollision(true) end)
            cuenta.devueltos = cuenta.devueltos + 1
        end
    end
    puestos = ahora
end

function Equipo.resumen()
    return string.format("equipo: %d sin choque, %d devueltos, %d recolgados (invitado)",
        cuenta.quitados, cuenta.devueltos, cuenta.colgados)
end

return Equipo
