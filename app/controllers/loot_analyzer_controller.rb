class LootAnalyzerController < ApplicationController
  rate_limit to: 20, within: 1.minute, only: :analyze, with: -> { render json: { error: "Too many requests — wait a minute." }, status: :too_many_requests }

  CURRENCY_ICONS = { "Gold Coin" => "/icons/items/3031.png", "Platinum Coin" => "/icons/items/3035.png", "Crystal Coin" => "/icons/items/3043.png" }.freeze

  CURRENCY_VALUES = {
    "gold coin"     => 1,
    "platinum coin" => 100,
    "crystal coin"  => 10_000
  }.freeze

  def index
    @servers = TibiaMarket.worlds
  end

  def analyze
    loot_text = params[:loot_text].to_s.strip
    server    = params[:server].to_s.strip

    if loot_text.blank?
      render json: { error: "Paste some loot text first." }, status: :unprocessable_entity
      return
    end

    if loot_text.length > 100_000
      render json: { error: "Loot text is too large." }, status: :unprocessable_entity
      return
    end

    unless TibiaMarket.worlds.include?(server)
      render json: { error: "Unknown server." }, status: :unprocessable_entity
      return
    end

    parsed = parse_loot(loot_text)
    items_by_lower = preload_items_for(parsed)

    results = parsed.map do |entry|
      name_key      = entry[:name].downcase.strip
      name_singular = name_key.end_with?("s") ? name_key.delete_suffix("s") : name_key
      currency_gp   = CURRENCY_VALUES[name_singular] || CURRENCY_VALUES[name_key]

      if currency_gp
        display_name = name_singular.split.map(&:capitalize).join(" ")
        name_slug    = display_name.gsub(" ", "_")
        {
          original_name:  entry[:name],
          matched_name:   display_name,
          quantity:       entry[:quantity],
          image_url:      CURRENCY_ICONS[display_name] || "https://www.tibiawiki.com.br/wiki/Special:FilePath/#{name_slug}.gif",
          npc_buy_price:  currency_gp,
          best_npc_buyer: nil,
          npc_location:   nil,
          market_item_id: nil,
          npc_total:      currency_gp * entry[:quantity],
          found:          true,
          is_currency:    true
        }
      else
        item = find_item(entry[:name], items_by_lower)
        if item
          best_buyer = item.best_buyer
          {
            original_name:    entry[:name],
            matched_name:     item.name,
            quantity:         entry[:quantity],
            image_url:        item.icon_url,
            npc_buy_price:    item.highest_npc_buy_price || 0,
            best_npc_buyer:   best_buyer&.npc_name,
            npc_location:     best_buyer&.npc_location,
            market_item_id:   item.market_item_id,
            npc_total:        (item.highest_npc_buy_price || 0) * entry[:quantity],
            found:            true,
            is_currency:      false
          }
        else
          {
            original_name:  entry[:name],
            matched_name:   nil,
            quantity:       entry[:quantity],
            image_url:      nil,
            npc_buy_price:  0,
            best_npc_buyer: nil,
            npc_location:   nil,
            market_item_id: nil,
            npc_total:      0,
            found:          false,
            is_currency:    false
          }
        end
      end
    end

    render json: {
      server:  server,
      results: results,
      market_ids: results.filter_map { |r| r[:market_item_id] }.uniq
    }
  end

  private

  def parse_loot(text)
    # ── ExperienceAnalyzer / loot tracker format ──────────────────────────────
    # Detects "Looted Items:" section and parses lines like "11721x a platinum coin"
    if text =~ /Looted Items:\s*\n(.*)/mi
      lines = $1.strip.split("\n")
      return lines.filter_map do |line|
        line = line.strip
        next if line.blank?
        # "NNNx a item name" or "NNNx an item name" or "NNNx item name"
        if line =~ /\A([\d,]+)x\s+(?:an?\s+)?(.+)\z/i
          { quantity: $1.delete(",").to_i, name: $2.strip }
        end
      end
    end

    # ── Battle log / manual paste format ──────────────────────────────────────
    # Strip "Loot of a/an SomeName:" prefix
    text = text.sub(/\ALoot of (?:a |an )?[^:]+:\s*/i, "")
    # Strip container header like "Backpack contains:" etc.
    text = text.sub(/\A[^:]{1,40}:\s*/i, "") if text =~ /\A[^:]{1,40}:/

    # Remove trailing period
    text = text.chomp(".")

    # Split on comma separators
    chunks = text.split(/,\s*/)

    chunks.filter_map do |chunk|
      chunk = chunk.strip
      next if chunk.blank?

      if chunk =~ /\A([\d,]+)\s+(.+)\z/
        { quantity: $1.delete(",").to_i, name: $2.strip }
      elsif chunk =~ /\Aan?\s+(.+)\z/i
        { quantity: 1, name: $1.strip }
      elsif chunk =~ /\A\d+\z/
        nil
      else
        { quantity: 1, name: chunk }
      end
    end
  end

  # Batch-load all exact/plural item candidates and their buy prices in 2 queries instead of N+1.
  def preload_items_for(entries)
    candidates = entries.each_with_object([]) do |entry, list|
      n = entry[:name].downcase.strip
      singular = n.end_with?("s") ? n.delete_suffix("s") : n
      next if CURRENCY_VALUES.key?(singular) || CURRENCY_VALUES.key?(n)

      list << n
      list << n.delete_suffix("s")  if n.end_with?("s")
      list << n.delete_suffix("es") if n.end_with?("es")
    end.uniq

    return {} if candidates.empty?

    Item.where("LOWER(name) IN (?)", candidates)
        .includes(:buy_prices)
        .index_by { |item| item.name.downcase }
  end

  def find_item(name, items_by_lower)
    n = name.downcase.strip

    # 1) Exact match, then singular ('s' / 'es') from the preloaded batch
    item = items_by_lower[n] ||
           (n.end_with?("s")  ? items_by_lower[n.delete_suffix("s")]  : nil) ||
           (n.end_with?("es") ? items_by_lower[n.delete_suffix("es")] : nil)
    return item if item

    # 2) Sanitized LIKE fallback — partial match (only for items not matched above)
    Item.includes(:buy_prices)
        .where("LOWER(name) LIKE ? ESCAPE '\\'", "%#{ActiveRecord::Base.sanitize_sql_like(n)}%")
        .first
  end
end
