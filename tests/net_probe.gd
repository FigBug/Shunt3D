extends SceneTree
## Headless connectivity probe: HOST=... PORT=... godot --headless --script tests/net_probe.gd
## Opens a raw ENet client to the server and reports CONNECTED / FAILED / TIMEOUT.

var peer := ENetMultiplayerPeer.new()
var t := 0.0


func _init() -> void:
	var host := OS.get_environment("HOST")
	var port := int(OS.get_environment("PORT")) if OS.get_environment("PORT") != "" else 7777
	if not host.is_valid_ip_address():
		host = IP.resolve_hostname(host, IP.TYPE_IPV4)
	var err := peer.create_client(host, port)
	print("create_client %s:%d -> %s" % [host, port, error_string(err)])


func _process(dt: float) -> bool:
	t += dt
	peer.poll()
	match peer.get_connection_status():
		MultiplayerPeer.CONNECTION_CONNECTED:
			print("CONNECTED after %.2fs" % t)
			peer.close()
			quit(0)
			return true
		MultiplayerPeer.CONNECTION_DISCONNECTED:
			print("FAILED after %.2fs" % t)
			quit(1)
			return true
	if t > 8.0:
		print("TIMEOUT")
		quit(2)
		return true
	return false
