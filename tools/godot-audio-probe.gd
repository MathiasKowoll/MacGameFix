# What a Godot 4 game's audio is made of, while it plays -- and, with a switch,
# the same game with one part of it turned off.
#
# Loaded into an exported game without changing it: an override.cfg beside the
# executable adds this as an autoload.
#
#     [autoload]
#     MgfAudioProbe="*C:/mgf-audio-probe.gd"
#
# It writes C:/mgf-audio-probe.log:
#   - the audio server: mix rate, latency, every bus with its volume, sends and
#     effects, and each effect's settings;
#   - every AudioStreamPlayer, 2D and 3D in the scene: what it plays, on which
#     bus, at what pitch, when it starts and stops;
#   - a playback position that jumps back (a restart or a seek) and an effect
#     setting that changes, counted per player and per effect, every 5 seconds.
#
# The switches are read from C:/mgf-audio-probe.cfg, if it is there:
#
#     [bypass]
#     effects=["1:0"]        ; bus 1's effect 0 off (bus:index), any number
#     all_effects=false      ; every effect on every bus off
#
#     [capture]
#     master=true            ; Godot's own master mix, as it leaves the mixer,
#     seconds=90             ; to C:/mgf-audio-capture.f32 (float32 stereo,
#                            ; interleaved, at the mix rate the log names)
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
extends Node

const LOG_PATH := "C:/mgf-audio-probe.log"
const CFG_PATH := "C:/mgf-audio-probe.cfg"
const CAP_PATH := "C:/mgf-audio-capture.f32"
const SUMMARY_EVERY_MS := 5000
const RESCAN_EVERY_MS := 1000

var _log: FileAccess
var _players: Array = []
var _last_pos := {}       # player instance id -> last playback position
var _was_playing := {}    # player instance id -> bool
var _jumps := {}          # player path -> backward jumps since the last summary
var _effect_last := {}    # "bus:idx:prop" -> last value
var _effect_changes := {} # "bus:idx:prop" -> changes since the last summary
var _next_rescan := 0
var _next_summary := 0
var _frames := 0
var _cap: AudioEffectCapture
var _cap_file: FileAccess
var _cap_until := 0
var _cap_frames := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_log = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	_w("probe loaded into %s, Godot %s" % [ProjectSettings.get_setting("application/config/name"), Engine.get_version_info().string])
	_w("mix rate %d Hz, output latency %.1f ms, %d buses, speaker mode %d" % [
		int(AudioServer.get_mix_rate()), AudioServer.get_output_latency() * 1000.0,
		AudioServer.bus_count, AudioServer.get_speaker_mode()])
	_apply_switches()
	_dump_buses()
	_rescan()


func _w(line: String) -> void:
	if _log:
		_log.store_line("%8d  %s" % [Time.get_ticks_msec(), line])
		_log.flush()


func _apply_switches() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CFG_PATH) != OK:
		_w("no %s: nothing bypassed" % CFG_PATH)
		return
	if cfg.get_value("bypass", "all_effects", false):
		for bus in AudioServer.bus_count:
			for idx in AudioServer.get_bus_effect_count(bus):
				AudioServer.set_bus_effect_enabled(bus, idx, false)
				_w("BYPASS bus %d effect %d (%s)" % [bus, idx, AudioServer.get_bus_effect(bus, idx).get_class()])
	for spec in cfg.get_value("bypass", "effects", []):
		var parts := String(spec).split(":")
		if parts.size() != 2:
			continue
		var bus := int(parts[0])
		var idx := int(parts[1])
		if bus < AudioServer.bus_count and idx < AudioServer.get_bus_effect_count(bus):
			AudioServer.set_bus_effect_enabled(bus, idx, false)
			_w("BYPASS bus %d effect %d (%s)" % [bus, idx, AudioServer.get_bus_effect(bus, idx).get_class()])
		else:
			_w("bypass %s: no such effect" % spec)
	if cfg.get_value("capture", "master", false):
		_cap = AudioEffectCapture.new()
		_cap.buffer_length = 1.0
		AudioServer.add_bus_effect(0, _cap)
		_cap_file = FileAccess.open(CAP_PATH, FileAccess.WRITE)
		_cap_until = Time.get_ticks_msec() + int(cfg.get_value("capture", "seconds", 90)) * 1000
		_w("CAPTURE master to %s: float32 stereo at %d Hz, %d s" % [
			CAP_PATH, int(AudioServer.get_mix_rate()), int(cfg.get_value("capture", "seconds", 90))])


func _drain_capture(now: int) -> void:
	if not _cap or not _cap_file:
		return
	var n := _cap.get_frames_available()
	if n > 0:
		_cap_file.store_buffer(_cap.get_buffer(n).to_byte_array())
		_cap_frames += n
	if now >= _cap_until:
		_cap_file.close()
		_cap_file = null
		_w("capture finished: %d frames written, %d discarded" % [_cap_frames, _cap.get_discarded_frames()])


func _effect_props(effect: AudioEffect) -> Array:
	var out := []
	for p in effect.get_property_list():
		if p.usage & PROPERTY_USAGE_EDITOR and p.type in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL]:
			out.append(p.name)
	return out


func _dump_buses() -> void:
	for bus in AudioServer.bus_count:
		_w("bus %d '%s': %.1f dB%s%s, sends to '%s', %d effects" % [
			bus, AudioServer.get_bus_name(bus), AudioServer.get_bus_volume_db(bus),
			" MUTED" if AudioServer.is_bus_mute(bus) else "",
			" BYPASS" if AudioServer.is_bus_bypassing_effects(bus) else "",
			AudioServer.get_bus_send(bus), AudioServer.get_bus_effect_count(bus)])
		for idx in AudioServer.get_bus_effect_count(bus):
			var e := AudioServer.get_bus_effect(bus, idx)
			var desc := PackedStringArray()
			for prop in _effect_props(e):
				desc.append("%s=%s" % [prop, e.get(prop)])
				_effect_last["%d:%d:%s" % [bus, idx, prop]] = e.get(prop)
			_w("    effect %d %s%s: %s" % [idx, e.get_class(),
				"" if AudioServer.is_bus_effect_enabled(bus, idx) else " (off)", ", ".join(desc)])


func _describe(p) -> String:
	var s: AudioStream = p.stream
	var what := "no stream"
	if s:
		what = "%s %s" % [s.get_class(), s.resource_path if s.resource_path != "" else "(embedded)"]
		if s is AudioStreamWAV:
			what += " %d Hz %s" % [s.get("mix_rate"), "stereo" if s.get("stereo") else "mono"]
		if "loop" in s:
			what += " loop=%s" % s.get("loop")
	return "%s [%s] bus=%s vol=%.1f pitch=%.2f %s" % [
		p.get_path(), p.get_class(), p.bus, p.volume_db, p.pitch_scale, what]


func _rescan() -> void:
	var found := []
	var root := get_tree().root
	for cls in ["AudioStreamPlayer", "AudioStreamPlayer2D", "AudioStreamPlayer3D"]:
		found.append_array(root.find_children("*", cls, true, false))
	for p in found:
		if not _players.has(p):
			_w("player %s" % _describe(p))
	_players = found


func _process(_delta: float) -> void:
	_frames += 1
	var now := Time.get_ticks_msec()
	_drain_capture(now)
	if now >= _next_rescan:
		_next_rescan = now + RESCAN_EVERY_MS
		_rescan()

	for p in _players:
		if not is_instance_valid(p):
			continue
		var id: int = p.get_instance_id()
		var playing: bool = p.playing
		if playing != _was_playing.get(id, false):
			_w("%s %s" % ["START" if playing else "stop ", _describe(p)])
			_was_playing[id] = playing
		if playing:
			var pos: float = p.get_playback_position()
			if _last_pos.has(id) and pos + 0.02 < _last_pos[id]:
				var key := str(p.get_path())
				_jumps[key] = _jumps.get(key, 0) + 1
			_last_pos[id] = pos
		else:
			_last_pos.erase(id)

	for bus in AudioServer.bus_count:
		for idx in AudioServer.get_bus_effect_count(bus):
			var e := AudioServer.get_bus_effect(bus, idx)
			for prop in _effect_props(e):
				var key := "%d:%d:%s" % [bus, idx, prop]
				var v = e.get(prop)
				if _effect_last.has(key) and _effect_last[key] != v:
					_effect_changes[key] = _effect_changes.get(key, 0) + 1
				_effect_last[key] = v

	if now >= _next_summary:
		_next_summary = now + SUMMARY_EVERY_MS
		var playing_now := []
		for p in _players:
			if is_instance_valid(p) and p.playing:
				playing_now.append(str(p.get_path()))
		_w("summary: %d frames, %d players playing %s" % [_frames, playing_now.size(), playing_now])
		if not _jumps.is_empty():
			_w("    playback jumped back: %s" % _jumps)
		if not _effect_changes.is_empty():
			var vals := {}
			for k in _effect_changes:
				vals[k] = "%d changes, now %s" % [_effect_changes[k], _effect_last[k]]
			_w("    effect settings changed: %s" % vals)
		_jumps.clear()
		_effect_changes.clear()
		_frames = 0
