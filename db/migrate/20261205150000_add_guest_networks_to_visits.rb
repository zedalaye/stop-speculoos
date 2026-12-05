# Visites sans compte : empreintes HMAC du réseau (IPv4, ou /64 IPv6) et du site (/48 IPv6)
# d'où elles viennent (GuestLimits), jamais l'adresse. Elles bornent les visites en attente
# par réseau, et sont effacées dès la modération (Visit). Vides pour les visites avec compte.
class AddGuestNetworksToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :guest_network, :string, limit: 32
    add_column :visits, :guest_site, :string, limit: 32
  end
end
