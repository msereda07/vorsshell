--!nonstrict
-- Embeddable Hardware / System tab panel (for Noctalia Control Center [[control_center.extra_tabs]]
-- or standalone `noctalia msg panel-toggle msereda07/vorsshell:system`).

local ui_h = require("./lib/ui_helpers.luau")
local tabMod = require("./lib/tab_system.luau")

local isOpen = false
local render
local view = tabMod.create(function()
  if isOpen then
    render()
  end
end)

render = function()
  panel.render(ui.column({ gap = 10, flexGrow = 1 }, {
    ui_h.panelHeader("Hardware & Fans", view.subtitle(), "cpu", view.headerActions()),
    ui.scroll({ key = "system-scroll", flexGrow = 1, gap = 10 }, {
      view.build(),
    }),
  }))
end

function onOpen(_context)
  isOpen = true
  view.onOpen()
  panel.setWantsSecondTicks(true)
  render()
end

function onClose()
  isOpen = false
  panel.setWantsSecondTicks(false)
  view.onClose()
end

function update()
  if isOpen then
    view.tick()
    render()
  end
end

function onConfigChanged()
  if isOpen then
    render()
  end
end
