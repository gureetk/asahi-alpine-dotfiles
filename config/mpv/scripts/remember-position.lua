-- Remembers where you are in a video while it plays. mpv by itself forgets the position when it opens
-- a video and only writes it again when you close the window, so it got lost if the Mac shut down, if
-- the stream broke off after sleeping, or if you closed the window while a video was still loading.

local path, position, length

local function save()
	local now = mp.get_property_number("time-pos")
	local total = mp.get_property_number("duration")
	-- Without these mpv would write a file with no position in it, over the one that has it
	if not path or not now or not total or not mp.get_property_bool("seekable")
		or mp.get_property_bool("partially-seekable") then return end
	position, length = now, total
	mp.commandv("write-watch-later-config")
end

mp.register_event("start-file", function()
	path, position, length = mp.get_property("path"), nil, nil
end)
mp.register_event("file-loaded", save)
mp.register_event("playback-restart", save)	-- also after skipping
mp.observe_property("pause", "bool", save)
mp.add_periodic_timer(10, function()
	if not mp.get_property_bool("core-idle") then save() end
end)
mp.add_hook("on_unload", 50, save)

-- Start from the beginning next time only if the video really played to its end
mp.register_event("end-file", function(event)
	if event.reason == "eof" and path and position and position >= length - 5 then
		mp.commandv("delete-watch-later-config", path)
	end
end)
