extends Node3D

const PORT := 7777 ## Any free port above 1024. The host and every client use the same one.
const MAX_PLAYERS := 6 ## The host and five clients.
const PLAYER := preload("res://steps/step_00_start/player.tscn")

@onready var menu: Control = $UI/Menu
@onready var address: LineEdit = $UI/Menu/Box/Address
@onready var status: Label = $UI/Status
@onready var players: Node3D = $Players
@onready var spawns: Node3D = $Spawns
@onready var spawner: MultiplayerSpawner = $PlayerSpawner

func _ready() -> void:
	spawner.spawn_function = make_player
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(show_status)
	multiplayer.connection_failed.connect(_on_connection_failed)

## The Host button: this game opens the port and waits for clients.
func host() -> void:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(PORT, MAX_PLAYERS - 1)
	if error != OK:
		status.text = "Could not host: %s" % error_string(error)
		return
	multiplayer.multiplayer_peer = peer
	menu.hide()
	add_player(1) ## The host plays too, and its peer id is always 1.
	show_status()

## The Join button: connect to the host at the address in the field.
func join() -> void:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(address.text, PORT)
	if error != OK:
		status.text = "Could not join: %s" % error_string(error)
		return
	multiplayer.multiplayer_peer = peer
	menu.hide()
	status.text = "Joining %s ..." % address.text

func show_status() -> void:
	var role := "Host" if multiplayer.is_server() else "Client"
	var peer_id := multiplayer.get_unique_id()
	var in_room := multiplayer.get_peers().size() + 1
	status.text = "%s, peer %d, %d in the room" % [role, peer_id, in_room]

func _on_peer_connected(id: int) -> void:
	if multiplayer.is_server():
		add_player(id)
	show_status()

func _on_peer_disconnected(id: int) -> void:
	if multiplayer.is_server():
		remove_player(id)
	show_status()

func _on_connection_failed() -> void:
	multiplayer.multiplayer_peer = null
	menu.show()
	status.text = "Could not connect to %s" % address.text

## Only the host spawns. The spawner then makes the same body on every client.
func add_player(id: int) -> void:
	spawner.spawn([id, players.get_child_count()])

func remove_player(id: int) -> void:
	var player := players.get_node_or_null(str(id))
	if player != null:
		player.queue_free()

## Runs on the host and on every client, with the same data: [peer id, slot].
func make_player(data: Array) -> Node:
	var player := PLAYER.instantiate() as Node3D
	player.name = str(data[0])
	player.transform = spawns.get_child(data[1]).transform
	player.set("tag_text", "Host" if data[1] == 0 else "Client %d" % data[1])
	player.set("look", data[1])
	return player
