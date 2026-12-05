extends Battle
## Tutoriel : petite bataille guidée. Les étapes s'affichent en haut à droite et ne se valident
## que lorsque le joueur fait vraiment l'action demandée (on observe l'état de la bataille).
## L'ennemi attend sans bouger que la bataille soit lancée (étape « Espace »).
## Proposé avant la première campagne (CampaignGuide.after_training) : la victoire mène alors à la
## carte de campagne, où le tutoriel guidé continue.

const TUTO_SEED := 4242

## Étapes : identifiant, titre, consigne. Les touches viennent des Options (reconfigurables).
var steps: Array[Dictionary] = []
var step := 0 ## Étape en cours (steps.size() = terminé)
var step_clock := 0.0 ## Temps passé sur l'étape en cours
var snapshot := {} ## Destinations des régiments au début de l'étape « déplacer »
var cards_at_start := true ## Cartes affichées au début de l'étape « cartes »
var help_at_start := false ## Aide dépliée au début de l'étape « aide »
var overlay: Control


func _ready() -> void:
	seed_override = TUTO_SEED
	is_tutorial = true
	if CampaignState.current != null:
		CampaignState.current.pending = {} # Le tutoriel n'est jamais une bataille de contrat
	super._ready()
	show_help = false
	messages.clear()
	build_steps()
	add_message("Tutoriel : suivez les consignes en haut à droite. Échap : menu pause.")
	var layer := CanvasLayer.new()
	layer.layer = 2
	add_child(layer)
	overlay = Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.draw.connect(draw_overlay)
	layer.add_child(overlay)
	begin_step()


func build_steps() -> void:
	var f := GameOptions.key_label("formation")
	var tab := GameOptions.key_label("cards")
	var f1 := GameOptions.key_label("help")
	steps = [
		{"id": "select", "title": "Sélectionner",
			"text": "Cliquez sur un de vos régiments (en bleu), ou glissez un cadre avec le clic gauche."},
		{"id": "move", "title": "Déplacer",
			"text": "Clic droit sur le sol : le régiment sélectionné y marche et fait face à la direction du mouvement."},
		{"id": "line", "title": "Tracer une ligne de front",
			"text": "Sélectionnez tout (Ctrl+A), puis maintenez le clic droit et glissez : la longueur du trait règle la largeur du front."},
		{"id": "formation", "title": "Changer de formation",
			"text": "Appuyez sur %s : ligne → colonne (plus rapide) → carré (lent, sans flanc ni dos)." % f},
		{"id": "run", "title": "Courir",
			"text": "Double clic droit sur le sol : le régiment court (x1,6) mais se fatigue vite (barre jaune)."},
		{"id": "cards", "title": "Les cartes des régiments",
			"text": "Appuyez sur %s : les cartes du bas (effectif, moral, endurance) se cachent ou reviennent." % tab},
		{"id": "help", "title": "L'aide",
			"text": "Appuyez sur %s : toutes les commandes s'affichent (encore %s pour les replier). Maj + clic droit enchaîne les ordres d'un régiment." % [f1, f1]},
		{"id": "start", "title": "Lancer la bataille",
			"text": "Placez vos troupes face à l'ennemi, en haut, puis appuyez sur Espace."},
		{"id": "fire", "title": "Tirer",
			"text": "Sélectionnez les archers (touche 3), puis clic droit sur un régiment ennemi : ils s'approchent à portée et tirent."},
		{"id": "cavalry", "title": "Charger",
			"text": "Sélectionnez la cavalerie (touche 4), puis clic droit sur les archers ennemis : la charge bat les archers. Évitez les piques !"},
		{"id": "win", "title": "Gagner",
			"text": "Piquiers contre la cavalerie, hommes d'armes contre les piquiers, frappez de flanc. Mettez l'ennemi en déroute !"},
	]


# ---------------------------------------------------------------- Armées et terrain réduits

## Champ dégagé au centre (pas d'embuscade surprise), quelques bois sur les côtés.
func generate_world() -> void:
	for c in [Vector2(420, 1000), Vector2(2780, 900), Vector2(2650, 1550)]:
		var r := 150.0
		forests.append([c, r])
		for j in int(r * r / 150.0):
			var a := rng.randf() * TAU
			var d := sqrt(rng.randf()) * r
			trees.append(c + Vector2(cos(a), sin(a)) * d)
	trees.sort_custom(func(a, b): return a.y < b.y)
	road_noise.seed = rng.randi()
	road_noise.frequency = 0.0075
	if not build_tiled_ground():
		build_procedural_ground()


func spawn_armies() -> void:
	var cx := WORLD_SIZE.x * 0.5
	# Joueur : un régiment de chaque type (touches 1 à 4)
	add_regiment(PLAYER, "spear", Vector2(cx - 170, 1620), Vector2.UP)
	add_regiment(PLAYER, "men_at_arms", Vector2(cx + 170, 1620), Vector2.UP)
	add_regiment(PLAYER, "archer", Vector2(cx, 1740), Vector2.UP)
	add_regiment(PLAYER, "cavalry", Vector2(cx + 520, 1680), Vector2.UP)
	# Ennemi : petite troupe, archers bien visibles derrière l'infanterie
	add_regiment(ENEMY, "spear", Vector2(cx - 140, 1060), Vector2.DOWN, 10)
	add_regiment(ENEMY, "men_at_arms", Vector2(cx + 150, 1060), Vector2.DOWN, 8)
	add_regiment(ENEMY, "archer", Vector2(cx + 420, 960), Vector2.DOWN, 12)


# ---------------------------------------------------------------- Étapes

func current_id() -> String:
	return str(steps[step]["id"]) if step < steps.size() else "done"


func finished() -> bool:
	return step >= steps.size()


func begin_step() -> void:
	step_clock = 0.0
	snapshot.clear()
	for r in player_regiments():
		snapshot[r.id] = r.dest
	cards_at_start = show_cards
	help_at_start = show_help


## Vrai quand l'action demandée par l'étape en cours a été faite.
func step_done() -> bool:
	match current_id():
		"select":
			return not selected_regiments().is_empty()
		"move":
			for r in player_regiments():
				if snapshot.has(r.id) and r.dest.distance_to(snapshot[r.id]) > 30.0:
					return true
		"line":
			var n := 0
			for r in player_regiments():
				if r.cols_override > 0:
					n += 1
			return n >= 2
		"formation":
			for r in player_regiments():
				if r.formation != Regiment.Formation.LINE:
					return true
		"run":
			for r in player_regiments():
				if r.running:
					return true
		"cards":
			return show_cards != cards_at_start
		"help":
			return show_help != help_at_start
		"start":
			return state != State.DEPLOY
		"fire":
			for r in player_regiments():
				if r.stats["ranged"] and r.target != null and r.target.team == ENEMY:
					return true
			for r in player_regiments():
				if r.stats["ranged"] and not r.is_dead() and not r.routing:
					return false
			return true # Plus d'archers : l'étape n'a plus d'objet
		"cavalry":
			for r in player_regiments():
				if r.type == "cavalry" and r.target != null and r.target.type == "archer":
					return true
			# Archers ennemis déjà détruits ou en fuite : l'étape n'a plus d'objet
			for r in regiments:
				if r.team == ENEMY and r.type == "archer" and not r.is_dead() and not r.routing:
					return false
			return true
		"win":
			return state == State.VICTORY
	return false


## Vérifie l'étape en cours et passe aux suivantes tant qu'elles sont faites.
func check_steps() -> void:
	while not finished() and step_done():
		add_message("Étape réussie : %s" % steps[step]["title"])
		step += 1
		begin_step()
		if finished():
			add_message("Tutoriel terminé ! Entrée : la campagne commence." if CampaignGuide.after_training else "Tutoriel terminé ! Échap : menu principal.")


func _process(delta: float) -> void:
	super._process(delta)
	if menu_open():
		return
	step_clock += delta
	check_steps()
	if overlay != null:
		overlay.visible = report_panel == null or not report_panel.visible # Le bilan le remplace
		overlay.queue_redraw()


## Avant la première campagne : la victoire (ou Échap à la fin) mène à la carte de campagne.
func continue_after_battle() -> void:
	if CampaignGuide.after_training and state == State.VICTORY:
		to_campaign()
	else:
		super.continue_after_battle()


func back_to_menu() -> void:
	if CampaignGuide.after_training:
		to_campaign()
	else:
		super.back_to_menu()


func to_campaign() -> void:
	CampaignGuide.after_training = false
	get_tree().change_scene_to_file("res://scenes/campaign.tscn")


## Espace ne lance la bataille qu'à l'étape prévue (l'ennemi attend jusque-là).
func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_SPACE and state == State.DEPLOY and not menu_open():
		var at := steps.map(func(s): return s["id"]).find("start")
		if step < at:
			add_message("Pas encore ! Terminez d'abord l'étape « %s »." % steps[step]["title"])
			get_viewport().set_input_as_handled()
			return
	super._unhandled_input(event)


# ---------------------------------------------------------------- Affichage

func draw_overlay() -> void:
	var vs := overlay.get_viewport_rect().size
	var f := ThemeDB.fallback_font
	var gold := Color(1, 0.84, 0.4)
	var w := 380.0 # Assez étroit pour laisser lisible le grand texte central du HUD
	var title := "TUTORIEL TERMINÉ"
	var head := "Bravo !"
	var hint := "Vous savez mener une compagnie. Échap : menu principal, Entrée : recommencer."
	if CampaignGuide.after_training:
		hint = "Vous savez mener une compagnie. Entrée : la campagne commence."
	var col := Color(1, 0.95, 0.85)
	if not finished():
		title = "TUTORIEL · étape %d / %d" % [step + 1, steps.size()]
		head = str(steps[step]["title"])
		hint = str(steps[step]["text"])
	if state == State.DEFEAT:
		hint = "Défaite… Entrée pour recommencer le tutoriel, Échap pour %s." % ("passer à la campagne" if CampaignGuide.after_training else "le menu")
		col = Color(1, 0.55, 0.4)
	var text_h := f.get_multiline_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, w - 28, 14).y
	var rect := Rect2(vs.x - w - 12, 40, w, 62 + text_h + 10 + steps.size() * 17)
	overlay.draw_rect(rect, Color(0.08, 0.06, 0.04, 0.88))
	overlay.draw_rect(rect, Color(0.6, 0.47, 0.25), false, 2.0)
	var p := rect.position + Vector2(14, 22)
	overlay.draw_string(f, p, title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.75, 0.72, 0.65))
	# Titre de l'étape qui pulse doucement pour attirer l'œil
	var pulse := 0.75 + 0.25 * sin(step_clock * 4.0)
	overlay.draw_string(f, p + Vector2(0, 22), head, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, gold * Color(1, 1, 1, pulse))
	overlay.draw_multiline_string(f, p + Vector2(0, 44), hint, HORIZONTAL_ALIGNMENT_LEFT, w - 28, 14, -1, col)
	var y := p.y + 40 + text_h + 14
	for i in steps.size():
		var c := Color(0.55, 0.85, 0.45) if i < step else (gold if i == step else Color(0.6, 0.57, 0.5))
		var mark := "✓" if i < step else ("▶" if i == step else "·")
		overlay.draw_string(f, Vector2(rect.position.x + 16, y), "%s  %s" % [mark, steps[i]["title"]], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, c)
		y += 17
