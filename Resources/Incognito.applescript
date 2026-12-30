on navigate(targetURL)
    with timeout of 10 seconds
        tell application id "com.google.Chrome"
            set privateWindow to make new window with properties {mode:"incognito"}
            set windowID to id of privateWindow
            if mode of window id windowID is not "incognito" then error "Private mode unavailable"
            set URL of active tab of window id windowID to targetURL
            activate
        end tell
    end timeout
end navigate
