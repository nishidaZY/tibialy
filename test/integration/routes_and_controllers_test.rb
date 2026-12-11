require "test_helper"

class RoutesAndControllersTest < ActionDispatch::IntegrationTest
  setup do
    @dsm = Item.create!(
      name: "Dragon Scale Mail",
      item_type: "Armor",
      weight: 114.0,
      highest_npc_buy_price: 40_000,
      market_item_id: 3386,
      avg_market_price: 55_000
    )
    @dsm.npc_prices.create!(npc_name: "Rashid", npc_location: "Traveling", price: 40_000, price_type: "buy")
    @dsm.npc_prices.create!(npc_name: "Shopkeeper", npc_location: "Edron", price: 100_000, price_type: "sell")

    @war_axe = Item.create!(
      name: "War Axe",
      item_type: "Axe",
      highest_npc_buy_price: 12_000,
      market_item_id: 3342,
      avg_market_price: 12_000
    )
    @war_axe.npc_prices.create!(npc_name: "Rashid", npc_location: "Traveling", price: 12_000, price_type: "buy")

    @non_market = Item.create!(
      name: "Quest Trophy",
      highest_npc_buy_price: 500,
      market_item_id: nil
    )
  end

  test "items index renders, searches, sorts, and handles fuzzy params" do
    get root_path
    assert_response :success
    assert_select "tbody tr a", text: "Dragon Scale Mail"
    assert_select "tbody tr a", text: "Quest Trophy", count: 0

    get root_path, params: { q: "Dragon", sort: "name" }
    assert_response :success
    assert_select "tbody tr a", text: "Dragon Scale Mail"
    assert_select "tbody tr a", text: "War Axe", count: 0

    get root_path, params: { fuzzy: ["War Axe"], sort: "value" }
    assert_response :success
    assert_select "tbody tr a", text: "War Axe"
    assert_select "tbody tr a", text: "Dragon Scale Mail", count: 0
  end

  test "items show renders item details and prices" do
    get item_path(@dsm.slug)
    assert_response :success
    assert_includes response.body, "Dragon Scale Mail"
    assert_includes response.body, "Rashid"
    assert_includes response.body, "Shopkeeper"
  end

  test "items names returns marketable item names with ETag support" do
    get names_items_path
    assert_response :success
    names = JSON.parse(response.body)
    assert_includes names, "Dragon Scale Mail"
    assert_not_includes names, "Quest Trophy"
    assert response.headers["ETag"].present?

    get names_items_path, headers: { "If-None-Match" => response.headers["ETag"] }
    assert_response :not_modified
  end

  test "items market_prices rejects unknown worlds or missing ids" do
    get market_prices_items_path, params: { world: "FakeWorld", item_ids: "3386" }
    assert_response :success
    assert_equal [], JSON.parse(response.body)

    get market_prices_items_path, params: { world: "Antica", item_ids: "abc" }
    assert_response :success
    assert_equal [], JSON.parse(response.body)
  end

  test "loot analyzer index and analyze endpoint handle Hunt Analyser, plurals, currency, and errors" do
    get loot_analyzer_path
    assert_response :success

    post analyze_loot_path, params: { loot_text: "", server: "Antica" }, as: :json
    assert_response :unprocessable_entity

    post analyze_loot_path, params: { loot_text: "1x gold coin", server: "InvalidWorld" }, as: :json
    assert_response :unprocessable_entity

    hunt_paste = <<~LOOT
      Session data: From 2026-01-01 to 2026-01-01
      Looted Items:
      1,250x a platinum coin
      2x a dragon scale mail
      3x war axes
      1x unknown mysterious thing
    LOOT

    post analyze_loot_path, params: { loot_text: hunt_paste, server: "Antica" }, as: :json
    assert_response :success

    json = JSON.parse(response.body)
    assert_equal "Antica", json["server"]
    assert_equal [3386, 3342], json["market_ids"]

    by_orig = json["results"].index_by { |r| r["original_name"] }
    assert_equal true, by_orig["platinum coin"]["is_currency"]
    assert_equal 125_000, by_orig["platinum coin"]["npc_total"]

    assert_equal "Dragon Scale Mail", by_orig["dragon scale mail"]["matched_name"]
    assert_equal 80_000, by_orig["dragon scale mail"]["npc_total"]
    assert_equal "Rashid", by_orig["dragon scale mail"]["best_npc_buyer"]

    assert_equal "War Axe", by_orig["war axes"]["matched_name"]
    assert_equal 36_000, by_orig["war axes"]["npc_total"]

    assert_equal false, by_orig["unknown mysterious thing"]["found"]
  end

  test "stash analyzer page and catalog endpoint work with ETag" do
    get stash_analyzer_path
    assert_response :success

    get stash_catalog_path
    assert_response :success
    catalog = JSON.parse(response.body)
    assert_kind_of Hash, catalog
    assert catalog.any?
    assert response.headers["ETag"].present?

    get stash_catalog_path, headers: { "If-None-Match" => response.headers["ETag"] }
    assert_response :not_modified
  end

  test "damage calculator, install, download, and health check routes work" do
    get damage_calculator_path
    assert_response :success

    get install_path
    assert_response :success

    get download_path("windows")
    assert_response :redirect

    get rails_health_check_path
    assert_response :success
  end
end
