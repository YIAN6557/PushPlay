-- Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
-- 先只读。写之前再按编号、双语标记、曲目顺序核对一次。
on run argv
	if application "Music" is not running then return "launch"
	set theID to text 4 thru -1 of item 1 of argv
	set marks to items 2 thru 3 of argv
	if marks contains "" then return "failed"
	set action to item 4 of argv
	set scopeID to my libraryID()
	if action is "create" then
		if scopeID is not item 5 of argv then return "removed"
		if (my candidates(marks)) is not {} then return "ambiguous"
		set mark to item 1 of marks
		tell application "Music" to set pl to make new user playlist with properties {name:"PushPlay", description:mark}
		tell application "Music" to set targetID to persistent ID of pl
		if not my writable(pl, targetID, marks) then return "failed"
		return targetID
	end if

	set ordered to my readAlbum(theID)
	if ordered is {} or scopeID is not my libraryID() then return "removed"
	if action is "prepare" then
		set targets to {}
		set previous to {}
		repeat with pl in my candidates(marks)
			tell application "Music" to set targetID to persistent ID of pl
			tell application "Music" to set oldIDs to persistent ID of every track of pl
			tell application "Music" to set currentID to persistent ID of pl
			if targetID is not currentID then return "removed"
			set end of targets to targetID
			set end of previous to my joined(oldIDs, ",")
		end repeat
		return my joined({scopeID, my joined(targets, ","), my joined(previous, ":"), my joined(ordered, ",")}, "|")
	end if
	if action is not "write" then return "failed"
	-- 曲目只留在限权的本机记录，不放进命令行。
	set recordText to read (POSIX file (item 5 of argv)) as «class utf8»
	set fields to my splitText(recordText, "|")
	if (count of fields) is not 4 or item 1 of fields is not scopeID then return "failed"
	if item 4 of fields is not my joined(ordered, ",") then return "removed"
	set targetID to item 2 of fields
	tell application "Music"
		set hits to every user playlist whose persistent ID is targetID
		if (count of hits) is not 1 then return "ambiguous"
		set pl to item 1 of hits
		set oldIDs to persistent ID of every track of pl
	end tell
	if item 3 of fields is not my joined(oldIDs, ",") then return "edited"
	if scopeID is not my libraryID() or not my writable(pl, targetID, marks) then return "edited"
	if oldIDs is not ordered then
		if oldIDs is not {} then
			tell application "Music" to delete every track of pl
		end if
		repeat with x in ordered
			if not my writable(pl, targetID, marks) then return "edited"
			tell application "Music" to duplicate (first track of library playlist 1 whose persistent ID is (contents of x)) to pl
		end repeat
	end if
	tell application "Music" to set actualIDs to persistent ID of every track of pl
	if actualIDs is not ordered then return "failed"
	if scopeID is not my libraryID() or not my writable(pl, targetID, marks) then return "edited"
	return targetID
end run

on libraryID()
	tell application "Music" to return persistent ID of library playlist 1
end libraryID

on candidates(marks)
	tell application "Music"
		set matchingLists to every user playlist whose name is "PushPlay"
		set found to {}
		repeat with pl in matchingLists
			if my marked(name of pl, description of pl, marks) then set end of found to contents of pl
		end repeat
		return found
	end tell
end candidates

on writable(pl, targetID, marks)
	if application "Music" is not running then return false
	tell application "Music"
		if class of pl is not user playlist then return false
		set info to properties of pl
		if persistent ID of info is not targetID or special kind of info is not none or smart of info then return false
		return my marked(name of info, description of info, marks)
	end tell
end writable

on readAlbum(theID)
	tell application "Music"
		set t to first track of library playlist 1 whose persistent ID is theID
		set a to album of t
		if a is "" or a is missing value then return {}
		set aa to album artist of t
		if aa is "" or aa is missing value then
			set who to artist of t
			set ids to persistent ID of (every track of library playlist 1 whose album is a and album artist is aa and artist is who)
			set discs to disc number of (every track of library playlist 1 whose album is a and album artist is aa and artist is who)
			set midIDs to persistent ID of (every track of library playlist 1 whose album is a and album artist is aa and artist is who)
			set nums to track number of (every track of library playlist 1 whose album is a and album artist is aa and artist is who)
			set afterIDs to persistent ID of (every track of library playlist 1 whose album is a and album artist is aa and artist is who)
		else
			set ids to persistent ID of (every track of library playlist 1 whose album is a and album artist is aa)
			set discs to disc number of (every track of library playlist 1 whose album is a and album artist is aa)
			set midIDs to persistent ID of (every track of library playlist 1 whose album is a and album artist is aa)
			set nums to track number of (every track of library playlist 1 whose album is a and album artist is aa)
			set afterIDs to persistent ID of (every track of library playlist 1 whose album is a and album artist is aa)
		end if
		if persistent ID of t is not theID then return {}
	end tell
	return my inOrder(ids, discs, nums, midIDs, afterIDs, theID)
end readAlbum

-- 不调用外部程序的辅助函数。
on marked(titleText, labelText, marks)
	considering case, diacriticals, hyphens, punctuation and white space
		return titleText is "PushPlay" and marks contains labelText
	end considering
end marked

on joined(valuesList, separator)
	set AppleScript's text item delimiters to separator
	return valuesList as text
end joined

on splitText(valueText, separator)
	set AppleScript's text item delimiters to separator
	return text items of valueText
end splitText

-- 读每列前后的编号逐项相同才按碟号、曲号排。
on inOrder(ids, discs, nums, midIDs, afterIDs, theID)
	if ids is not midIDs or ids is not afterIDs or ids does not contain theID then return {}
	if (count of ids) is not (count of discs) or (count of ids) is not (count of nums) then return {}
	set out to {}
	set ks to {}
	repeat with i from 1 to count of ids
		set partID to item i of discs
		set trackID to item i of nums
		if partID is missing value then set partID to 0
		if trackID is missing value then set trackID to 0
		set k to partID * 1000000 + trackID
		set p to (count of ks) + 1
		repeat while p > 1 and (item (p - 1) of ks) > k
			set p to p - 1
		end repeat
		if p > (count of ks) then
			set end of ks to k
			set end of out to item i of ids
		else if p is 1 then
			set beginning of ks to k
			set beginning of out to item i of ids
		else
			set ks to (items 1 thru (p - 1) of ks) & {k} & (items p thru -1 of ks)
			set out to (items 1 thru (p - 1) of out) & {item i of ids} & (items p thru -1 of out)
		end if
	end repeat
	return out
end inOrder
