-- Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
-- 取封面，存成文件。参数：pl-xxx 或 al-xxx，输出路径
on run argv
  set theID to text 4 thru -1 of item 1 of argv
  if application "Music" is not running then return "launch"
  tell application "Music"
    if item 1 of argv starts with "pl-" then
      set t to track 1 of (first playlist whose persistent ID is theID)
    else
      set t to first track of library playlist 1 whose persistent ID is theID
    end if
    if (count of artworks of t) is 0 then return "none"
    set d to raw data of artwork 1 of t
  end tell
  set f to open for access (POSIX file (item 2 of argv)) with write permission
  try
    set eof f to 0
    write d to f
  on error
    close access f
    return "failed"
  end try
  close access f
  return "ok"
end run
