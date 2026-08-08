local Diagnostics = {}

function Diagnostics.log_status(root, logger, reason)
    local status = root:status()
    status.reason = reason or "requested"
    logger:emit("INFO", "runtime_status", status)
    return status
end

function Diagnostics.log_capabilities(root, logger, reason)
    local count = 0
    for key, capability in pairs(root.capabilities or {}) do
        if type(capability) == "table" then
            count = count + 1
            logger:emit("INFO", "capability", {
                capability = key,
                missing = capability.missing == "" and "none"
                    or capability.missing,
                reason = reason or "requested",
                required = capability.required,
                status = capability.status,
            })
        end
    end
    return count
end

return Diagnostics
