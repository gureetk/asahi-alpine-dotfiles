-- Says on screen when a video plays on the processor instead of the M1's video chip. mpv switches by
-- itself when the chip can't play a format, or doesn't start, and doesn't mention it.

local shown = false

local function look()
	local video = mp.get_property_native("current-tracks/video")
	if shown or not video or video.image or mp.get_property("hwdec-current") ~= "no" then return end
	shown = true
	local text = (video.codec or "this"):upper() .. " video: playing on the processor, not on the video chip"
	mp.osd_message(text, 8)
	mp.msg.warn(text)
end

mp.register_event("start-file", function() shown = false end)
mp.register_event("playback-restart", look)
mp.observe_property("hwdec-current", "string", look)
