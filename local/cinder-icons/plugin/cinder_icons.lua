-- cinder-icons runtime entrypoint.
if vim.g.loaded_cinder_icons then
  return
end
vim.g.loaded_cinder_icons = true
require("cinder_icons")
