-- ============================================
-- Item notices — client: the server's word that an item came or went, handed to the page
-- ============================================
--
-- server/item_notices.lua says what changed; html/js/hint.js shows it in the hint capsule.

RegisterNetEvent('whip_core:client:itemNotice', function(n)
    if type(n) ~= 'table' then return end
    n.action = 'itemNotice'
    SendNUIMessage(n)
end)
