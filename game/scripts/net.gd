class_name Net
extends Node
## Calls to the local spell server (server.js). Every call returns a Dictionary;
## on failure it holds "error".

var base := "http://127.0.0.1:5173"


func _ready() -> void:
	var env := OS.get_environment("SPELL_SERVER")
	if env != "":
		base = env.trim_suffix("/")


func _request(path: String, method: int, headers: PackedStringArray, body: PackedByteArray, timeout: float) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	var err := http.request_raw(base + path, headers, method, body)
	if err != OK:
		http.queue_free()
		return {error = "cannot reach the spell server (%s)" % error_string(err)}
	var r: Array = await http.request_completed
	http.queue_free()
	if r[0] != HTTPRequest.RESULT_SUCCESS:
		return {error = "cannot reach the spell server at %s" % base}
	var text: String = (r[3] as PackedByteArray).get_string_from_utf8()
	var data = JSON.parse_string(text)
	if not data is Dictionary:
		return {error = "bad answer from the server (HTTP %d)" % r[1]}
	if r[1] >= 400 and not data.has("error"):
		data.error = "HTTP %d" % r[1]
	return data


func get_json(path: String) -> Dictionary:
	return await _request(path, HTTPClient.METHOD_GET, PackedStringArray(), PackedByteArray(), 10.0)


func post_json(path: String, body: Dictionary) -> Dictionary:
	return await _request(path, HTTPClient.METHOD_POST, PackedStringArray(["Content-Type: application/json"]),
		JSON.stringify(body).to_utf8_buffer(), 180.0)


## Raw 16 kHz mono 16-bit PCM.
func post_bytes(path: String, body: PackedByteArray) -> Dictionary:
	return await _request(path, HTTPClient.METHOD_POST, PackedStringArray(["Content-Type: application/octet-stream"]), body, 90.0)
