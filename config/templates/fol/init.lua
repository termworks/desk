local desk = require("desk")

desk.on.check(function(ctx)
  if desk.sys.has("nix") then
    return
  end
  desk.warn("nix is not installed, so the flake dev shell and .env.lua will not work here")

  local missing = {}
  for _, tool in ipairs({ "fol" }) do
    if not desk.sys.has(tool) then
      missing[#missing + 1] = tool
    end
  end
  if #missing > 0 then
    desk.warn("  and these are not on $PATH either: " .. table.concat(missing, ", "))
    desk.warn("  `make build` will not work until one of those is fixed")
  end
end)
