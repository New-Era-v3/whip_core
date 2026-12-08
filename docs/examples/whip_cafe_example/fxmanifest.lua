-- The café from whip's tutorial (docs.html: Your First Resource, then Your First Job): a coffee item,
-- a counter that sells it, and a job with baristas who clock on, brew coffee and get paid.
-- Every line is explained in the docs.

fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'whip_cafe_example'
description 'The tutorial café: an item, a counter, a job (whip example)'
version '1.0.0'

dependency 'whip_core'
whip_requires '1.6.2'

shared_scripts {
    '@whip_core/lib/satellite.lua',   -- WHIP's helper: gives you Whip.register and Whip.core
    'shared.lua',
}
server_script 'server.lua'
client_script 'client.lua'

-- The coffee's picture, at html/img/items/<item key>. The inventory shows only pictures listed here.
files {
    'html/img/items/*.webp',
}
