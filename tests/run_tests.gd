extends SceneTree
## The tests of Co-op 02: godot --headless --path . -s res://tests/run_tests.gd
##
## Every test starts its peers in this one process. Each peer is the main scene of a step in a SubViewport of its own (its own World3D,
## so the rooms do not collide) with a SceneMultiplayer of its own (SceneTree.set_multiplayer on the peer's path), and the peers talk
## over ENet on localhost, as separate windows do. The keys are one Input for the whole process, so a key pressed here is pressed in
## every peer at once: what each peer does with it is what the tests read.
##
## Waits are in seconds of the wall clock: ENet's handshake and its timeouts run on it, while a headless frame is much shorter than 1/60 s.

const STEPS := ["step_00_start", "step_01_names_and_list", "step_02_ready_flags", "step_03_start_the_run", "step_04_leaving", "step_05_turning_joiners_away"]
const WAIT_SECONDS := 6.0 ## How long a test waits for the network before it fails.
const ENET_REFUSE_SECONDS := 40.0 ## How long a seventh client may wait for an answer that never comes (ENet's own timeout is about 30 s).

var failures := 0
var _peers: Array[Dictionary] = [] ## {viewport, main, path}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await test_every_step_loads()
	await test_names_and_the_list()
	await test_a_long_name_that_is_taken_is_eighteen_characters_and_still_fits_a_row()
	await test_ready_flags_and_start_button()
	await test_the_start_gives_everyone_a_named_body()
	await test_a_slot_that_a_leaver_freed_is_given_twice_before_the_start()
	await test_what_step_3_does_when_the_host_quits()
	await test_leaving_and_rejoining_the_lobby()
	await test_a_host_that_quits_and_a_client_that_leaves_a_running_game()
	await test_a_game_that_joins_a_running_one_before_any_check()
	await test_join_refusal_turns_away_a_running_game_and_a_seventh_player()
	await test_two_games_connect_for_the_last_place()
	await test_join_refusal_against_the_limit_of_enet_and_refuse_new_connections()
	await test_what_disconnect_peer_does_to_the_reason_that_is_still_on_its_way()
	print("TESTS %s: %d failures" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func check(ok: bool, what: String) -> void:
	if ok:
		print("  ok   ", what)
	else:
		failures += 1
		printerr("  FAIL ", what)


# ---------------------------------------------------------------- peers in one process

func start_peers(step: String, count: int) -> Array[Dictionary]:
	var scene: PackedScene = load("res://steps/%s/main.tscn" % step)
	for i: int in count:
		var viewport := SubViewport.new()
		viewport.name = "Peer%d" % (i + 1)
		viewport.own_world_3d = true
		viewport.size = Vector2i(320, 180)
		root.add_child(viewport)
		var main := scene.instantiate()
		var path := NodePath("%s/%s" % [viewport.get_path(), main.name])
		set_multiplayer(SceneMultiplayer.new(), path)
		viewport.add_child(main)
		_peers.append({viewport = viewport, main = main, path = path})
	await process_frame
	return _peers.duplicate()


## Leaves the network and frees the scene of every peer in the same frame, clients first, so no body runs a tick without its peer.
func stop_peers() -> void:
	_peers.reverse()
	for peer: Dictionary in _peers:
		var main: Node = peer.main
		main.multiplayer.multiplayer_peer = null
		(peer.viewport as Node).free()
		set_multiplayer(null, peer.path)
	_peers.clear()
	for action: String in ["move_forward", "move_back", "move_left", "move_right"]:
		Input.action_release(action)
	await process_frame


## A closed window: the game's peer goes and its scene is freed in the same frame, as the end of a process does, so no body ticks without its peer.
func close_window(peer: Dictionary) -> void:
	(peer.main as Node).multiplayer.multiplayer_peer = null
	(peer.viewport as Node).free()
	set_multiplayer(null, peer.path)
	_peers.erase(peer)
	await process_frame


func wait_for(done: Callable, seconds := WAIT_SECONDS) -> bool:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < seconds * 1000.0:
		if done.call():
			return true
		await process_frame
	return bool(done.call())


func frames(count: int) -> void:
	for i: int in count:
		await physics_frame


func main_of(peer: Dictionary) -> Node:
	return peer.main as Node


func lobby_of(peer: Dictionary) -> Dictionary:
	return main_of(peer).get("lobby") as Dictionary


func names_of(peer: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for entry: Dictionary in lobby_of(peer).values():
		out.append(String(entry.name))
	return out


func rows_of(peer: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for row: Node in (main_of(peer).get("list") as Node).get_children():
		if not row.is_queued_for_deletion():
			out.append((row as Label).text)
	return out


func row_nodes_of(peer: Dictionary) -> Array[Label]:
	var out: Array[Label] = []
	for row: Node in (main_of(peer).get("list") as Node).get_children():
		if not row.is_queued_for_deletion():
			out.append(row as Label)
	return out


func status_of(peer: Dictionary) -> String:
	return (main_of(peer).get("status") as Label).text


func set_name_of(peer: Dictionary, text: String) -> void:
	(main_of(peer).get("player_name") as LineEdit).text = text


func body(peer: Dictionary, id: int) -> CharacterBody3D:
	return main_of(peer).get_node_or_null("Players/%d" % id) as CharacterBody3D


func bodies(peer: Dictionary) -> Array[String]:
	var names: Array[String] = []
	for child: Node in main_of(peer).get_node("Players").get_children():
		if not child.is_queued_for_deletion():
			names.append(String(child.name))
	names.sort()
	return names


func peer_id(peer: Dictionary) -> int:
	return main_of(peer).multiplayer.get_unique_id()


## The host takes the first peer, the others join one after the other, each with the name given, as people press the buttons. Waits until every
## peer in the lobby holds the same list.
func fill_lobby(peers: Array[Dictionary], names: Array[String]) -> bool:
	set_name_of(peers[0], names[0])
	main_of(peers[0]).call("host")
	for i: int in range(1, names.size()):
		set_name_of(peers[i], names[i])
		main_of(peers[i]).call("join")
		if not await wait_for(func() -> bool: return lobby_of(peers[0]).size() == i + 1):
			return false
	return await wait_for(func() -> bool:
		for i: int in names.size():
			if lobby_of(peers[i]).size() != names.size():
				return false
		return true)


func press(peer: Dictionary, button_path: String) -> void:
	((main_of(peer).get_node(button_path)) as Button).pressed.emit()


# ---------------------------------------------------------------- the tests

func test_every_step_loads() -> void:
	print("every step's main scene runs")
	for step: String in STEPS:
		var peers := await start_peers(step, 1)
		await frames(10)
		check(is_instance_valid(peers[0].main), "%s: main.tscn runs" % step)
		await stop_peers()


func test_names_and_the_list() -> void:
	print("step 1: names, and a list that every game draws")
	var peers := await start_peers("step_01_names_and_list", 5)
	var typed: Array[String] = ["Mia", "Jonas", "Mia", "", "A name that is much too long"]
	check(await fill_lobby(peers, typed), "five peers are in the lobby and every one holds the list")
	var want: Array[String] = ["Mia", "Jonas", "Mia 2", "Player", "A name that is m"]
	for peer: Dictionary in peers:
		check(names_of(peer) == want, "%s holds %s" % [peer.viewport.name, ", ".join(names_of(peer))])
	check(lobby_of(peers[0]).keys()[0] == 1, "the host is the first entry, with peer id 1")
	var ids: Array = lobby_of(peers[0]).keys()
	for i: int in range(1, 5):
		check(ids[i] == peer_id(peers[i]), "entry %d belongs to the peer id of %s" % [i, peers[i].viewport.name])
	for peer: Dictionary in peers:
		check(rows_of(peer).size() == 5, "%s draws five rows" % peer.viewport.name)
		check((main_of(peer).get("title") as Label).text == "Lobby: 5 of 6", "%s says Lobby: 5 of 6" % peer.viewport.name)
		check(not (main_of(peer).get("menu") as Control).visible and (main_of(peer).get("lobby_panel") as Control).visible, "%s shows the lobby and not the menu" % peer.viewport.name)
		check(bodies(peer).is_empty(), "%s has no body yet: nobody gets one before the start" % peer.viewport.name)
	check(status_of(peers[0]) == "Host, peer 1" and status_of(peers[1]) == "Client, peer %d" % peer_id(peers[1]), "the status names the role and the peer id")
	# a game that closes leaves the list of everybody
	main_of(peers[1]).multiplayer.multiplayer_peer = null
	check(await wait_for(func() -> bool: return lobby_of(peers[0]).size() == 4 and lobby_of(peers[2]).size() == 4 and lobby_of(peers[4]).size() == 4),
		"a client that closes its game leaves the list of the host and of the others")
	check("Jonas" not in names_of(peers[0]) and "Jonas" not in names_of(peers[3]), "Jonas is gone from every list")
	await stop_peers()


func test_a_long_name_that_is_taken_is_eighteen_characters_and_still_fits_a_row() -> void:
	print("step 5: clean_name cuts a name to 16 characters, and the number of a taken name comes after the cut")
	var peers := await start_peers("step_05_turning_joiners_away", 3)
	var typed: Array[String] = ["Mia", "  A name that is much too long  ", "A name that is much too long"]
	check(await fill_lobby(peers, typed), "three peers are in the lobby")
	var want: Array[String] = ["Mia", "A name that is m", "A name that is m 2"]
	check(names_of(peers[0]) == want, "the host holds %s" % ", ".join(names_of(peers[0])))
	check(names_of(peers[0])[1].length() == 16 and names_of(peers[0])[2].length() == 18, "the cut name is 16 characters, the taken one is 18 (the cut, then ' 2')")
	var widest := 0.0
	for row: Label in row_nodes_of(peers[0]):
		widest = maxf(widest, row.get_minimum_size().x)
	print("MEASURED the widest row of the list (%s) is %.0f units wide in a panel of 380" % [rows_of(peers[0])[2], widest])
	check(widest < 380.0, "the longest row (a taken 16-character name and its state) fits the panel's 380 units")
	await stop_peers()


func test_ready_flags_and_start_button() -> void:
	print("step 2: ready flags, and a Start button that waits for them")
	var peers := await start_peers("step_02_ready_flags", 3)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(peers, typed), "three peers are in the lobby")
	var start := main_of(peers[0]).get("start_button") as Button
	var jonas_id := peer_id(peers[1])
	var lea_id := peer_id(peers[2])
	check(lobby_of(peers[0])[1].ready and not lobby_of(peers[0])[jonas_id].ready and not lobby_of(peers[0])[lea_id].ready, "the host is ready by itself, the clients are not")
	check(start.visible and start.disabled, "Start shows on the host and is grey while two flags are down")
	for i: int in [1, 2]:
		var ready_button := main_of(peers[i]).get("ready_button") as Button
		check(ready_button.visible and ready_button.text == "Ready" and not (main_of(peers[i]).get("start_button") as Button).visible, "%s has a Ready button and no Start button" % peers[i].viewport.name)
	check(not (main_of(peers[0]).get("ready_button") as Button).visible, "the host has no Ready button")
	press(peers[1], "UI/Lobby/Box/Ready")
	check(await wait_for(func() -> bool: return lobby_of(peers[0])[jonas_id].ready and lobby_of(peers[2])[jonas_id].ready and lobby_of(peers[1])[jonas_id].ready),
		"Jonas presses Ready, and his flag is up on every game")
	check(not lobby_of(peers[0])[lea_id].ready and start.disabled, "Lea's flag is still down, and Start stays grey")
	check((main_of(peers[1]).get("ready_button") as Button).text == "Not ready", "Jonas's button now reads Not ready")
	check(rows_of(peers[2])[1] == "Jonas    ready" and rows_of(peers[2])[2] == "Lea    not ready", "Lea's list reads: %s" % " | ".join(rows_of(peers[2])))
	check(row_nodes_of(peers[2])[1].modulate.is_equal_approx(Color(0.45, 0.9, 0.55)) and row_nodes_of(peers[2])[2].modulate.is_equal_approx(Color(0.62, 0.64, 0.7)), "a ready row is green and a waiting row is grey")
	press(peers[2], "UI/Lobby/Box/Ready")
	check(await wait_for(func() -> bool: return not start.disabled), "Lea presses Ready, and Start lights up on the host")
	check(not (main_of(peers[1]).get("start_button") as Button).visible, "a client never sees Start")
	press(peers[1], "UI/Lobby/Box/Ready")
	check(await wait_for(func() -> bool: return start.disabled and not lobby_of(peers[2])[jonas_id].ready), "Jonas takes his flag down, and Start goes grey again")
	# a client's message changes the flag of its sender and of nobody else
	main_of(peers[2]).rpc_id(1, "set_ready", true)
	await wait_for(func() -> bool: return lobby_of(peers[0])[lea_id].ready)
	check(lobby_of(peers[0])[lea_id].ready and lobby_of(peers[0])[1].ready and not lobby_of(peers[0])[jonas_id].ready, "Lea's message changes Lea's flag only")
	await stop_peers()


func test_the_start_gives_everyone_a_named_body() -> void:
	print("step 3: the start, and a body for everyone in the lobby")
	var peers := await start_peers("step_03_start_the_run", 3)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(peers, typed), "three peers are in the lobby")
	main_of(peers[0]).call("start_run")
	await frames(30)
	check(bodies(peers[0]).is_empty(), "Start does nothing while two flags are down")
	press(peers[1], "UI/Lobby/Box/Ready")
	press(peers[2], "UI/Lobby/Box/Ready")
	var start := main_of(peers[0]).get("start_button") as Button
	check(await wait_for(func() -> bool: return not start.disabled), "both clients are ready, Start is lit")
	press(peers[0], "UI/Lobby/Box/Start")
	var jonas_id := peer_id(peers[1])
	var lea_id := peer_id(peers[2])
	var want: Array[String] = ["1", str(jonas_id), str(lea_id)]
	want.sort()
	check(await wait_for(func() -> bool:
		for peer: Dictionary in peers:
			if bodies(peer) != want:
				return false
		return true), "every game has the three bodies: %s" % ", ".join(want))
	for peer: Dictionary in peers:
		check(not (main_of(peer).get("lobby_panel") as Control).visible, "%s has left the lobby for the room" % peer.viewport.name)
		check(int(main_of(peer).get("state")) == 2, "%s is in the state RUN" % peer.viewport.name)
		check((body(peer, 1).get("tag") as Label3D).text == "Mia" and (body(peer, jonas_id).get("tag") as Label3D).text == "Jonas" and (body(peer, lea_id).get("tag") as Label3D).text == "Lea",
			"the tags read Mia, Jonas and Lea on %s" % peer.viewport.name)
	var spawns: Node3D = main_of(peers[0]).get_node("Spawns")
	for slot: int in 3:
		var id: int = [1, jonas_id, lea_id][slot]
		for peer: Dictionary in peers:
			if body(peer, id).global_position.distance_to((spawns.get_child(slot) as Node3D).global_position) > 0.05:
				check(false, "body %d does not stand on spawn spot %d on %s" % [id, slot + 1, peer.viewport.name])
	check(true, "the bodies stand on the spawn spots in the order of the list")
	for peer: Dictionary in peers:
		check(body(peer, jonas_id).get_multiplayer_authority() == jonas_id and (peer.viewport as SubViewport).get_camera_3d() == body(peer, peer_id(peer)).get("camera"),
			"%s is the authority of its own body and looks through it" % peer.viewport.name)
	check((main_of(peers[0]).get("start_button") as Button).disabled == false, "(the Start button is not hidden by the run, the whole panel is)")
	# a client that leaves a running game takes its body with it, and the lobby does not come back
	main_of(peers[2]).multiplayer.multiplayer_peer = null
	check(await wait_for(func() -> bool: return bodies(peers[0]).size() == 2 and bodies(peers[1]).size() == 2), "Lea's body is gone on the host and on Jonas's game")
	await frames(10)
	check(not (main_of(peers[1]).get("lobby_panel") as Control).visible and not (main_of(peers[0]).get("lobby_panel") as Control).visible, "the lobby panel stays away in a running game")
	await stop_peers()


func test_join_refusal_turns_away_a_running_game_and_a_seventh_player() -> void:
	print("step 5: the host turns away a running game and a seventh player, and says why")
	var peers := await start_peers("step_05_turning_joiners_away", 8)
	var six: Array[Dictionary] = peers.slice(0, 6)
	var typed: Array[String] = ["Mia", "Jonas", "Lea", "Ben", "Zoe", "Finn"]
	check(await fill_lobby(six, typed), "six peers are in the lobby")
	var seen := [6] ## the most entries any game's list held while the seventh knocked
	var watcher := func() -> void:
		for peer: Dictionary in six:
			seen[0] = maxi(seen[0], lobby_of(peer).size())
	process_frame.connect(watcher)
	var seventh := peers[6]
	set_name_of(seventh, "Kai")
	var started := Time.get_ticks_msec()
	main_of(seventh).call("join")
	var said_full := await wait_for(func() -> bool: return status_of(seventh) == "The lobby is full: the limit is 6 players.", 10.0)
	var answered := (Time.get_ticks_msec() - started) / 1000.0
	check(said_full, "the seventh game is told: %s (after %.2f s)" % [status_of(seventh), answered])
	print("MEASURED the seventh game hears the reason after %.2f s" % answered)
	check((main_of(seventh).get("menu") as Control).visible, "it is back at the menu")
	await frames(30)
	process_frame.disconnect(watcher)
	check(seen[0] == 6, "no list ever held more than six entries (the most: %d)" % seen[0])
	for peer: Dictionary in six:
		check(names_of(peer) == typed, "%s still holds the six names" % peer.viewport.name)
	check(await wait_for(func() -> bool: return main_of(peers[0]).multiplayer.get_peers().size() == 5), "the refused game hung up: the host has five clients again")
	check(lobby_of(peers[0]).size() == 6, "and the list of the host holds six")
	for i: int in range(1, 6):
		press(six[i], "UI/Lobby/Box/Ready")
	var start := main_of(peers[0]).get("start_button") as Button
	check(await wait_for(func() -> bool: return not start.disabled), "all five clients are ready")
	press(peers[0], "UI/Lobby/Box/Start")
	check(await wait_for(func() -> bool: return bodies(six[5]).size() == 6), "the run starts: six bodies")
	var late := peers[7]
	set_name_of(late, "Noa")
	started = Time.get_ticks_msec()
	main_of(late).call("join")
	var said_started := await wait_for(func() -> bool: return status_of(late) == "The game has already started.", 10.0)
	answered = (Time.get_ticks_msec() - started) / 1000.0
	check(said_started, "a game that joins a running one is told: %s (after %.2f s)" % [status_of(late), answered])
	print("MEASURED a late game hears the reason after %.2f s" % answered)
	await frames(30)
	check(bodies(peers[0]).size() == 6 and lobby_of(peers[0]).size() == 6, "the run goes on with six bodies")
	for peer: Dictionary in six:
		check(not (main_of(peer).get("lobby_panel") as Control).visible, "%s did not get the lobby back" % peer.viewport.name)
	await stop_peers()


func test_two_games_connect_for_the_last_place() -> void:
	print("step 5: two games connect in the same moment, and one place is left in the list")
	var peers := await start_peers("step_05_turning_joiners_away", 7)
	var five: Array[Dictionary] = peers.slice(0, 5)
	var typed: Array[String] = ["Mia", "Jonas", "Lea", "Ben", "Zoe"]
	check(await fill_lobby(five, typed), "five peers are in the lobby")
	var full := "The lobby is full: the limit is 6 players."
	set_name_of(peers[5], "Finn")
	set_name_of(peers[6], "Kai")
	main_of(peers[5]).call("join")
	main_of(peers[6]).call("join")
	check(await wait_for(func() -> bool: return lobby_of(peers[0]).size() == 6 and (status_of(peers[5]) == full or status_of(peers[6]) == full)), "the list holds six and one of the two games is told: the lobby is full")
	await frames(30)
	var told := int(status_of(peers[5]) == full) + int(status_of(peers[6]) == full)
	check(told == 1 and lobby_of(peers[0]).size() == 6, "exactly one game is turned away (%d told), and the list still holds six" % told)
	var first := peers[5] if names_of(peers[0]).has("Finn") else peers[6]
	check(names_of(first) == names_of(peers[0]), "the other one is in the list and holds the same six names: %s" % ", ".join(names_of(peers[0])))
	await stop_peers()


func test_join_refusal_against_the_limit_of_enet_and_refuse_new_connections() -> void:
	print("what join_refusal replaces: ENet's own limit, and refuse_new_connections")
	# Step 4 still asks ENet for MAX_PLAYERS - 1 clients: a seventh game gets no answer at all, and the connection fails when ENet gives up.
	var old := await start_peers("step_04_leaving", 7)
	var typed: Array[String] = ["Mia", "Jonas", "Lea", "Ben", "Zoe", "Finn"]
	var six: Array[Dictionary] = old.slice(0, 6)
	check(await fill_lobby(six, typed), "step 4: six peers are in the lobby")
	var failed := [false]
	var seventh: Node = old[6].main
	seventh.multiplayer.connection_failed.connect(func() -> void: failed[0] = true)
	var started := Time.get_ticks_msec()
	seventh.call("join")
	while not failed[0] and Time.get_ticks_msec() - started < ENET_REFUSE_SECONDS * 1000.0:
		await process_frame
	var waited := (Time.get_ticks_msec() - started) / 1000.0
	check(failed[0], "step 4: a seventh game gets connection_failed after %.1f s" % waited)
	check((seventh.get("status") as Label).text == "Could not connect to 127.0.0.1", "and its status says only: %s" % (seventh.get("status") as Label).text)
	print("MEASURED step 4: the seventh game waits %.1f s and hears no reason" % waited)
	await stop_peers()
	# refuse_new_connections, the one property: what does the joining game see?
	var peers := await start_peers("step_05_turning_joiners_away", 3)
	var names: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(peers.slice(0, 2), names.slice(0, 2)), "step 5: two peers are in the lobby")
	(main_of(peers[0]).multiplayer.multiplayer_peer as MultiplayerPeer).refuse_new_connections = true
	var events: Array[String] = []
	var third: Node = peers[2].main
	third.multiplayer.connection_failed.connect(func() -> void: events.append("connection_failed"))
	third.multiplayer.connected_to_server.connect(func() -> void: events.append("connected_to_server"))
	third.multiplayer.server_disconnected.connect(func() -> void: events.append("server_disconnected"))
	set_name_of(peers[2], "Lea")
	started = Time.get_ticks_msec()
	third.call("join")
	await wait_for(func() -> bool: return not events.is_empty(), 40.0)
	waited = (Time.get_ticks_msec() - started) / 1000.0
	print("MEASURED refuse_new_connections: the joining game sees %s after %.2f s, its status says: %s" % [events, waited, (third.get("status") as Label).text])
	await wait_for(func() -> bool: return "server_disconnected" in events or "connection_failed" in events, 60.0)
	waited = (Time.get_ticks_msec() - started) / 1000.0
	print("MEASURED refuse_new_connections: after %.1f s the joining game has seen %s, its status says: %s" % [waited, events, (third.get("status") as Label).text])
	check(lobby_of(peers[0]).size() == 2, "the host's lobby still holds two with refuse_new_connections set")
	await stop_peers()


func test_a_slot_that_a_leaver_freed_is_given_twice_before_the_start() -> void:
	print("step 0: a body's slot is the number of bodies in the room, so a leaver hands the next game a slot that is taken")
	var peers := await start_peers("step_00_start", 4)
	var host := main_of(peers[0])
	host.call("host")
	for i: int in range(1, 3):
		main_of(peers[i]).call("join")
		check(await wait_for(func() -> bool: return host.get_node("Players").get_child_count() == i + 1), "game %d joins and the host holds %d bodies, one per slot" % [i + 1, i + 1])
	var third_id := peer_id(peers[2])
	var third_spot := (body(peers[0], third_id).position * Vector3(1.0, 0.0, 1.0))
	await close_window(peers[1])
	check(await wait_for(func() -> bool: return host.get_node("Players").get_child_count() == 2), "the second game leaves: the count of bodies drops to two")
	main_of(peers[3]).call("join")
	check(await wait_for(func() -> bool: return host.get_node("Players").get_child_count() == 3), "a fourth game joins: three bodies again")
	var fourth_id := peer_id(peers[3])
	var fourth_spot := (body(peers[0], fourth_id).position * Vector3(1.0, 0.0, 1.0))
	check(fourth_spot.distance_to(third_spot) < 0.01, "its slot is two, the slot the third game still holds: both bodies stand at %s" % [str(fourth_spot)])
	print("MEASURED the third game's body stands at %s, the fourth game's body at %s" % [str(third_spot), str(fourth_spot)])
	await stop_peers()


func test_what_step_3_does_when_the_host_quits() -> void:
	print("step 3: a host that quits, before step 4 handles it")
	var peers := await start_peers("step_03_start_the_run", 3)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(peers, typed), "three peers are in the lobby")
	await close_window(peers[0])
	var jonas: Node = peers[1].main
	await wait_for(func() -> bool: return jonas.multiplayer.multiplayer_peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED, 10.0)
	await frames(30)
	var panel_visible := (jonas.get("lobby_panel") as Control).visible
	var menu_visible := (jonas.get("menu") as Control).visible
	check(panel_visible and not menu_visible, "Jonas still shows the lobby (%s) and no menu (%s), with %d rows, and no way out but closing the game" % [panel_visible, menu_visible, rows_of(peers[1]).size()])
	print("MEASURED step 3 after the host quit: connection status %d, status line '%s'" % [jonas.multiplayer.multiplayer_peer.get_connection_status(), status_of(peers[1])])
	await stop_peers()
	# in a run, with the own body's camera current: which camera does the viewport take when that body is freed?
	var run := await start_peers("step_03_start_the_run", 2)
	var two: Array[String] = ["Mia", "Jonas"]
	check(await fill_lobby(run, two), "two peers are in the lobby")
	press(run[1], "UI/Lobby/Box/Ready")
	var start := main_of(run[0]).get("start_button") as Button
	check(await wait_for(func() -> bool: return not start.disabled), "Jonas is ready")
	press(run[0], "UI/Lobby/Box/Start")
	var own_id := peer_id(run[1])
	check(await wait_for(func() -> bool: return body(run[1], own_id) != null and bodies(run[1]).size() == 2), "the run has two bodies")
	var viewport := run[1].viewport as SubViewport
	check(viewport.get_camera_3d() == body(run[1], own_id).get("camera"), "Jonas looks through his own body's camera")
	body(run[1], own_id).free()
	await frames(2)
	var room_camera: Camera3D = main_of(run[1]).get("room_camera") if main_of(run[1]).get("room_camera") != null else main_of(run[1]).get_node("RoomCamera")
	print("MEASURED after his own body is freed the viewport's camera is %s (the room camera: %s)" % [str(viewport.get_camera_3d()), str(viewport.get_camera_3d() == room_camera)])
	await stop_peers()


func test_leaving_and_rejoining_the_lobby() -> void:
	print("step 4: leaving the lobby, rejoining it, and a host that quits")
	var peers := await start_peers("step_04_leaving", 3)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(peers, typed), "three peers are in the lobby")
	var first_id := peer_id(peers[1])
	press(peers[1], "UI/Lobby/Box/Ready")
	check(await wait_for(func() -> bool: return lobby_of(peers[0])[first_id].ready), "Jonas is ready")
	press(peers[1], "UI/Lobby/Box/Leave")
	check(await wait_for(func() -> bool: return names_of(peers[0]) == ["Mia", "Lea"] and names_of(peers[2]) == ["Mia", "Lea"]), "Jonas presses Leave: the host and Lea hold Mia and Lea")
	check((main_of(peers[1]).get("menu") as Control).visible and not (main_of(peers[1]).get("lobby_panel") as Control).visible, "Jonas is back at the menu")
	check(status_of(peers[1]) == "You left the game.", "his status says: %s" % status_of(peers[1]))
	check(rows_of(peers[0]).size() == 2 and (main_of(peers[0]).get("title") as Label).text == "Lobby: 2 of 6", "the host draws two rows, Lobby: 2 of 6")
	# rejoin: a new connection, a new peer id, the name from the field, and the flag is down
	set_name_of(peers[1], "Jonas")
	main_of(peers[1]).call("join")
	check(await wait_for(func() -> bool: return names_of(peers[0]) == ["Mia", "Lea", "Jonas"] and names_of(peers[1]).size() == 3), "Jonas joins again and is listed last: %s" % ", ".join(names_of(peers[0])))
	var second_id := peer_id(peers[1])
	check(not lobby_of(peers[0])[second_id].ready and (main_of(peers[1]).get("ready_button") as Button).text == "Ready", "his flag is down again and his button reads Ready")
	print("MEASURED Jonas had peer id %d, then %d" % [first_id, second_id])
	# a host that quits: every client hears server_disconnected and is back at the menu
	var started := Time.get_ticks_msec()
	press(peers[0], "UI/Lobby/Box/Leave")
	check(await wait_for(func() -> bool: return (main_of(peers[1]).get("menu") as Control).visible and (main_of(peers[2]).get("menu") as Control).visible, 8.0), "the host presses Leave: both clients are back at the menu")
	var gone := (Time.get_ticks_msec() - started) / 1000.0
	check(status_of(peers[1]) == "The host left the game." and status_of(peers[2]) == "The host left the game.", "they say: %s" % status_of(peers[1]))
	check(lobby_of(peers[1]).is_empty() and not (main_of(peers[2]).get("lobby_panel") as Control).visible, "their lists are gone and the lobby is closed")
	check((main_of(peers[0]).get("menu") as Control).visible and status_of(peers[0]) == "You left the game.", "the host is at the menu too")
	print("MEASURED the clients hear the host go after %.2f s" % gone)
	# and the games can start again: host, join
	set_name_of(peers[1], "Jonas")
	set_name_of(peers[0], "Mia")
	main_of(peers[1]).call("host")
	main_of(peers[0]).call("join")
	check(await wait_for(func() -> bool: return names_of(peers[1]) == ["Jonas", "Mia"] and names_of(peers[0]) == ["Jonas", "Mia"]), "a new lobby with Jonas as host and Mia as client works")
	await stop_peers()


func test_a_host_that_quits_and_a_client_that_leaves_a_running_game() -> void:
	print("step 4: leaving a running game")
	var peers := await start_peers("step_04_leaving", 3)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(peers, typed), "three peers are in the lobby")
	press(peers[1], "UI/Lobby/Box/Ready")
	press(peers[2], "UI/Lobby/Box/Ready")
	var start := main_of(peers[0]).get("start_button") as Button
	check(await wait_for(func() -> bool: return not start.disabled), "everyone is ready")
	press(peers[0], "UI/Lobby/Box/Start")
	check(await wait_for(func() -> bool: return bodies(peers[2]).size() == 3 and bodies(peers[1]).size() == 3), "the run has three bodies")
	var lea_id := peer_id(peers[2])
	# a closed window ends its connection without any code of ours: the host hears peer_disconnected, the other games lose the body through the spawner
	await close_window(peers[2])
	check(await wait_for(func() -> bool: return bodies(peers[0]).size() == 2 and bodies(peers[1]).size() == 2), "Lea closes her window in a running game: her body is gone for the host and for Jonas")
	check(body(peers[0], lea_id) == null and not lobby_of(peers[0]).has(lea_id), "no body and no entry of peer %d is left on the host" % lea_id)
	await frames(10)
	check(not (main_of(peers[0]).get("lobby_panel") as Control).visible and not (main_of(peers[1]).get("lobby_panel") as Control).visible, "the lobby stays away in a running game")
	# and the host's window closes: Jonas hears server_disconnected, loses every body and is back at the menu
	await close_window(peers[0])
	check(await wait_for(func() -> bool: return (main_of(peers[1]).get("menu") as Control).visible, 8.0), "the host quits a running game: Jonas is back at the menu")
	check(bodies(peers[1]).is_empty() and status_of(peers[1]) == "The host left the game.", "with an empty room and the line: %s" % status_of(peers[1]))
	# close_connection only queues the bodies for deletion (queue_free), so the camera of Jonas's own body leaves the tree at the end of the frame, not before it.
	# Then Camera3D's exit_world calls clear_current, and the viewport takes the first camera of its set that is in the tree: the set keeps its keys in the order
	# they came in and moves only the last key into a hole, so the RoomCamera, which entered with the scene, before any body, is always that first one.
	# A check in the same frame as the queue_free would still see the body's camera; the wait is for the end of that frame, never for luck.
	var room_back := await wait_for(func() -> bool: return (peers[1].viewport as SubViewport).get_camera_3d() == main_of(peers[1]).get_node("RoomCamera"), 2.0)
	check(room_back, "and the room camera looks at the empty room again, with no call of ours")
	await stop_peers()


func test_a_game_that_joins_a_running_one_before_any_check() -> void:
	print("step 4: what a game that joins a running one sees, before the host checks anyone")
	var peers := await start_peers("step_04_leaving", 4)
	var three: Array[Dictionary] = peers.slice(0, 3)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(three, typed), "three peers are in the lobby")
	press(peers[1], "UI/Lobby/Box/Ready")
	press(peers[2], "UI/Lobby/Box/Ready")
	var start := main_of(peers[0]).get("start_button") as Button
	check(await wait_for(func() -> bool: return not start.disabled), "everyone is ready")
	press(peers[0], "UI/Lobby/Box/Start")
	check(await wait_for(func() -> bool: return bodies(peers[2]).size() == 3), "the run has three bodies")
	var late := peers[3]
	set_name_of(late, "Noa")
	main_of(late).call("join")
	var connected := await wait_for(func() -> bool: return main_of(late).multiplayer.get_peers().size() == 1)
	await wait_for(func() -> bool: return false, 4.0)
	check(connected, "the late game is connected to the host")
	check(not (main_of(late).get("menu") as Control).visible and not (main_of(late).get("lobby_panel") as Control).visible, "it shows neither the menu nor a lobby")
	var late_id := peer_id(late)
	check(lobby_of(late).is_empty() and body(late, late_id) == null, "it has no list and no body of its own (it sees %d bodies of the others)" % bodies(late).size())
	print("MEASURED the late game holds %d bodies, camera is the room's: %s" % [bodies(late).size(), str((late.viewport as SubViewport).get_camera_3d() == main_of(late).get_node("RoomCamera"))])
	check(lobby_of(peers[0]).size() == 3, "the host never lists it")
	print("MEASURED the late game says: %s" % status_of(late))
	await stop_peers()


func test_what_disconnect_peer_does_to_the_reason_that_is_still_on_its_way() -> void:
	print("what disconnect_peer does to a reason that is still on its way (why the host lets the refused game close its own connection)")
	var peers := await start_peers("step_05_turning_joiners_away", 3)
	var typed: Array[String] = ["Mia", "Jonas", "Lea"]
	check(await fill_lobby(peers, typed), "step 5: three peers are in the lobby")
	var reason := "The lobby is full: the limit is 6 players."
	var kicked := peers[2]
	var seen := [false] ## whether the reason ever stood in the status line of the kicked game
	var watcher := func() -> void:
		if status_of(kicked) == reason:
			seen[0] = true
	process_frame.connect(watcher)
	var host := main_of(peers[0])
	var id := peer_id(kicked)
	# the check as it would be with a kick: the reason goes out with the RPC, and in the same frame the host kicks the game
	Callable(host, "refuse").rpc_id(id, reason)
	(host.multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id)
	var heard_host_left := await wait_for(func() -> bool: return status_of(kicked) == "The host left the game.", 10.0)
	await frames(30)
	process_frame.disconnect(watcher)
	print("MEASURED with disconnect_peer the refused game keeps the reason %s and says: %s" % [seen[0], status_of(kicked)])
	check(not seen[0], "with disconnect_peer the reason never reaches the game")
	check(heard_host_left, "and the game says: %s" % status_of(kicked))
	await stop_peers()
