local weights = { 8, 4, 2, 1 }

local function digitDots(digit)
    local dots = {}
    for index, weight in ipairs(weights) do
        local active = math.floor(digit / weight) % 2 == 1
        dots[index] = active and "●" or "○"
    end

    return dots
end

local function verticalDigit(dots)
    local labels = {}
    for index, dot in ipairs(dots) do
        labels[index] = ui.label({ text = dot })
    end
    return ui.column({ align = "center" }, labels)
end

function update()
    local now = os.date("*t", math.floor(noctalia.nowMs() / 1000))
    local vertical = barWidget.isVertical()
    local groups = {}
    for index, value in ipairs({ now.hour, now.min, now.sec }) do
        local tens = digitDots(math.floor(value / 10))
        local ones = digitDots(value % 10)
        if vertical then
            groups[index] = ui.column({ gap = 4, align = "center" }, {
                verticalDigit(tens),
                verticalDigit(ones),
            })
        else
            groups[index] = table.concat(tens) .. " " .. table.concat(ones)
        end
    end

    if vertical then
        barWidget.render(ui.column({ gap = 8, align = "center" }, groups))
    else
        barWidget.render(ui.label({
            text = table.concat(groups, "  "),
            baseline = "inkCentered",
        }))
    end
    barWidget.setTooltip(string.format("%02d:%02d:%02d", now.hour, now.min, now.sec))
end
