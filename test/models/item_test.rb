require "test_helper"

class ItemTest < ActiveSupport::TestCase
  test "generates slug on validation and enforces uniqueness" do
    item = Item.create!(name: "Dragon Scale Mail", highest_npc_buy_price: 40_000, market_item_id: 3386, avg_market_price: 50_000)
    assert_equal "dragon-scale-mail", item.slug
    assert_equal 25, item.market_premium_pct

    dup = Item.new(name: "Dragon Scale Mail")
    assert_not dup.valid?
    assert_includes dup.errors[:slug], "has already been taken"
  end

  test "search escapes SQL LIKE wildcards" do
    Item.create!(name: "100% Pure Gold", market_item_id: 9001)
    Item.create!(name: "1000 Pure Gold", market_item_id: 9002)

    results = Item.search("100%")
    assert_equal ["100% Pure Gold"], results.pluck(:name)
  end

  test "best_buyer returns highest buy price and avoids N+1 when preloaded" do
    item = Item.create!(name: "Magic Plate Armor", highest_npc_buy_price: 90_000, market_item_id: 3366)
    item.npc_prices.create!(npc_name: "Cheap NPC", npc_location: "Thais", price: 50_000, price_type: "buy")
    item.npc_prices.create!(npc_name: "Rashid", npc_location: "Traveling", price: 90_000, price_type: "buy")
    item.npc_prices.create!(npc_name: "Seller NPC", npc_location: "Venore", price: 120_000, price_type: "sell")

    loaded = Item.includes(:buy_prices).find(item.id)
    queries = []
    sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] unless payload[:name] == "SCHEMA"
    end
    buyer = loaded.best_buyer
    ActiveSupport::Notifications.unsubscribe(sub)

    assert_equal "Rashid", buyer.npc_name
    assert_empty queries, "Expected 0 extra SQL queries when buy_prices is preloaded, got: #{queries}"
  end
end
