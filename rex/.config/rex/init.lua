local plugins = os.getenv("HOME") .. "/.config/rex/plugins/"
dofile(plugins .. "breadcrumbs/init.lua")
dofile(plugins .. "obsidian/init.lua")
dofile(plugins .. "thrall/init.lua")

rex.bind("ctrl+cmd+t", "new_subtab")
rex.bind("ctrl+cmd+o", "insert_obsidian_note")

rex.action({
  name = "smart_split",
  title = "Smart Split",
  description = "Open a terminal below a tall pane or to the right of a wide or square pane.",
  args = { label = "string?", cwd = "string?", shell = "string?", command = "array?" },
  run = function(ctx, args)
    local size = assert(rex.block.call("com.superlogical.terminal", "size", {
      block_id = ctx.block_id,
    }))
    local width = size.columns * size.cell_width_px
    local height = size.rows * size.cell_height_px
    return assert(rex.session.new_split({
      anchor_id = ctx.block_id,
      direction = height > width and "vertical" or "horizontal",
      side = "after",
      focus = true,
      layout = rex.layout.block({
        flavor = "com.superlogical.terminal.shell",
        label = args.label,
        options = { cwd = args.cwd, shell = args.shell, command = args.command },
      }),
    }))
  end,
})
