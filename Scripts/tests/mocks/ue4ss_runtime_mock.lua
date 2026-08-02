local BaseMock = require("tests.mock_ue4ss")

local RuntimeMock = {}

function RuntimeMock.new(options)
    return BaseMock.new(options)
end

return RuntimeMock
