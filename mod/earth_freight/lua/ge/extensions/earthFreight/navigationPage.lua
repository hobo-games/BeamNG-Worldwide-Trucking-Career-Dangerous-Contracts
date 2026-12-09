local config = require('earthFreight/navigationConfig')
local M = {}
local root = '/ui/stickman/'
local extensions = { html = 'text/html', js = 'text/javascript', css = 'text/css', svg = 'image/svg+xml' }
local assetNames = {}
for _, path in ipairs({
  'index.html', 'style.css', 'app.js', 'maps.js', 'navigation.js', 'navigation-host.js',
  'navigation-worker.js', 'routing-client.js', 'route-preferences.js', 'telemetry.js', 'valhalla.js',
  'voice.js', 'destination.js', 'favicon.svg', 'assets/stickman-cropped.svg',
  'vendor/maplibre/maplibre-gl.js', 'vendor/maplibre/maplibre-gl.css',
  'vendor/leaflet/leaflet.js', 'vendor/leaflet/leaflet.css',
}) do
  assetNames[path] = extensions[path:match('%.(%w+)$')]
end

function M.config()
  return { freeRouting = type(config.endpoint) == 'string' and config.endpoint ~= '',
    endpoint = config.endpoint, clientId = config.clientId, publicEnabled = config.publicEnabled == true }
end

function M.new(reader)
  local assets = {}
  return function(path)
    if path == '' then path = 'index.html' end
    local contentType = assetNames[path]
    if not contentType or type(reader) ~= 'function' then return nil end
    if not assets[path] then
      local ok, content = pcall(reader, root .. path)
      if not ok or type(content) ~= 'string' then return nil end
      if path == 'index.html' then content = content:gsub('([%a]+)="%./', '%1="/navigation/') end
      assets[path] = content
    end
    return contentType .. '; charset=utf-8', assets[path]
  end
end

return M
