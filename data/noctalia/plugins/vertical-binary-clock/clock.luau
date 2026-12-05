local weights = { 8, 4, 2, 1 }
local displayedSecond

local function digitRow(key, digit)
    local dots = {}
    for index, weight in ipairs(weights) do
        local active = math.floor(digit / weight) % 2 == 1
        dots[index] = ui.box({
            key = tostring(weight),
            width = 16,
            height = 16,
            radius = 8,
            fill = active and "primary" or "#00000000",
        })
    end

    return ui.row({ key = key, gap = 8 }, dots)
end

local function renderCurrentTime()
    local second = math.floor(noctalia.nowMs() / 1000)
    if second == displayedSecond then
        return
    end

    local now = os.date("*t", second)
    desktopWidget.render(ui.column({ gap = 8 }, {
        digitRow("hour-tens", math.floor(now.hour / 10)),
        digitRow("hour-ones", now.hour % 10),
        digitRow("minute-tens", math.floor(now.min / 10)),
        digitRow("minute-ones", now.min % 10),
        digitRow("second-tens", math.floor(now.sec / 10)),
        digitRow("second-ones", now.sec % 10),
    }))
    displayedSecond = second
end

function update()
    desktopWidget.setNeedsFrameTick(true)
    renderCurrentTime()
end

function onFrameTick()
    renderCurrentTime()
end
