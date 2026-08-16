local Guard = require("no_zoe_autosave_guard")

Guard.install(_G, {
    target_save_directory = "23F28B874FC25B71A0340A811A8B9D91",
    retry_interval_ms = 1000,
    guard_interval_ms = 5000,
})
