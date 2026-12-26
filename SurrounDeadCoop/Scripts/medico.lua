-- Sangrado, huesos rotos e infeccion de los invitados.
--
-- El juego los empieza en la PC del anfitrion, pero para pararlos o curarlos avisa solo a la
-- del invitado, donde no hay nada que parar: sangraban hasta morir aunque usaran vendas.
local U = require("util")
local Ganchos = require("ganchos")

local Medico = {}
Medico.REVISION_MS = 500

local COMPONENTE = "/Game/Blueprints/Components/MedicalComponent.MedicalComponent_C"
local VIDA_MS = 2000
local OBJETO = "ItemID_28_01CA27D84AF7D1014D9E2E83894C1848"
local SALTO, SALTO_ROTO = 600, 400

-- Cuanto dura cada uno en el juego, y la funcion que lo termina.
local DOLENCIAS = {
    { estado = "Bleed?", ms = 11000, parar = "Time_Bleed" },
    { estado = "HeavyBleed?", ms = 15000, parar = "Time_HeavyBleed" },
    { estado = "BrokenBone?", ms = 270000, parar = "Time_BrokenBone" },
}
local CURAS = { -- efecto que dice quitar el objeto = que hacer si el jugador lo tiene
    ["Bleed"] = { estado = "Bleed?", funcion = "Time_Bleed" },
    ["Heavy Bleed"] = { estado = "HeavyBleed?", funcion = "Time_HeavyBleed" },
    ["Broken Bone"] = { estado = "BrokenBone?", funcion = "Time_BrokenBone" },
    ["Infection"] = { estado = "Infection?", funcion = "InfectionState", valor = true },
    ["Subdue Infection"] = { estado = "Infection?", funcion = "InfectionState", valor = false },
}
local TEXTOS = {
    ["Bleed"] = "Estás sangrando: ponte una venda.",
    ["Heavy Bleed"] = "Tienes una hemorragia grave: ponte una venda.",
    ["Broken Bone"] = "Te has roto un hueso: necesitas una férula.",
    ["Radiation"] = "La radiación te está enfermando.",
    ["Infection"] = "Estás infectado: necesitas una cura.",
}

local pacientes, paradas, curas -- [cuerpo] = { [estado] = ms seguidos, vida = ms }

function Medico.reiniciar() pacientes, paradas, curas = {}, 0, 0 end
Medico.reiniciar()

local function revisarCuerpo(cuerpo, p)
    local m = cuerpo.MedicalComponent
    for _, d in ipairs(DOLENCIAS) do
        p[d.estado] = m[d.estado] == true and (p[d.estado] or 0) + Medico.REVISION_MS or 0
        if p[d.estado] >= d.ms then
            m[d.parar](m)
            p[d.estado] = 0
            paradas = paradas + 1
        end
    end
    -- El aviso de la vida puede perderse por el camino, y solo sale cuando cambia.
    p.vida = (p.vida or 0) + Medico.REVISION_MS
    if p.vida >= VIDA_MS then
        p.vida = 0
        cuerpo:SendHealthToClient(m.Health)
    end
end

function Medico.revisar(modo, invitados)
    if modo ~= "anfitrion" then return end
    local quedan = {}
    for _, inv in ipairs(invitados) do
        local cuerpo = inv.mando:K2_GetPawn()
        if U.esPersonaje(cuerpo) and cuerpo["PlayerDead?"] ~= true then
            local nombre = cuerpo:GetFullName()
            quedan[nombre] = pacientes[nombre] or {}
            U.intentar("revisar la salud", function() revisarCuerpo(cuerpo, quedan[nombre]) end)
        end
    end
    pacientes = quedan
end

local function alConsumir(cuerpo, info)
    if not U.deInvitado(cuerpo) then return end
    local objeto, m = info:get()[OBJETO], cuerpo.MedicalComponent
    if not U.valido(objeto) then return end
    local quita = objeto.RemoveMedicalEffects
    for i = 1, #quita do
        local c = CURAS[quita[i]:ToString()]
        if c and m[c.estado] == true then
            m[c.funcion](m, c.valor)
            curas = curas + 1
        end
    end
end

-- Los textos salian en la pantalla del anfitrion, y con la pierna rota el invitado seguia
-- intentando saltar como si nada: el anfitrion lo devolvia al suelo a tirones.
local function alCambiarEfecto(componente, efecto, empieza)
    local cuerpo = componente:GetOwner()
    if not U.esMio(cuerpo) then return end
    local cual, si = efecto:get():ToString(), empieza:get() == true
    if cual == "Broken Bone" then cuerpo.CharacterMovement.JumpZVelocity = si and SALTO_ROTO or SALTO end
    if si and TEXTOS[cual] then U.aviso("%s", TEXTOS[cual]) end
end

function Medico.enganchar()
    Ganchos.poner("anfitrion", U.PERSONAJE, "ConsumeItem", alConsumir)
    Ganchos.poner("invitado", COMPONENTE, "Client_CreateMedUI", alCambiarEfecto)
end

function Medico.resumen()
    return string.format("salud de los invitados: %d dolencias terminadas, %d curadas con objetos (anfitrion)", paradas, curas)
end

return Medico
