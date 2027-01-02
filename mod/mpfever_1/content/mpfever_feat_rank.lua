-- MPFever: company rank progression game options for "one company per player" mode (#726).
-- Declaration-only module so the lobby's Game options page, the dedicated server's settings window and the
-- in-game Game tab expose the option like the others (off by default). Read by mpfever_progression.lua
-- (PG.scaleOn / PG.grow) from st.opts; MPFEVER_RANKSCALE=1 / 0 (tests) still overrides it.
local M = {}
M.ID = "rank"
M.OPTIONS = {
	{ id = "rankscale",
		title = { "Progression des rangs adaptée", "Scale company rank XP" },
		desc = { "En mode une entreprise par joueur, multiplie l'expérience gagnée sur la croissance des villes par le nombre d'entreprises actives (plafonnée à la population totale), pour progresser à peu près au rythme du solo quand vous vous partagez la carte.",
			"In one company per player mode, scales each company's earned town-growth XP by the number of active companies (capped at total world population), so splitting the map progresses at closer to normal single-player speed." },
		modes = "separate" },
}

return M
