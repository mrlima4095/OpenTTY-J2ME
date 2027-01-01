return {
    name = "image-name",
    version = "image-version",
    description = "Description of image",
    env = {
        VERSION = "",
        PATCH = "",
        RELEASE = "stable",
    },
    sources_version = "",
    packages = {
        "xterm",
        ""
    },
    -- Embedded sources.lua for this version (used by docker pull/install).
    sources = [=[
return {
    version = "27.1",
    mirror = {
        ["xterm"] = { remote = "sys/x11/xterm.lua", here = "/bin/xterm", description = "MIDlet Terminal" }
    }
}
]=],
}
