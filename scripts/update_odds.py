import json
import os
import time
import re
import unicodedata
from datetime import datetime, timezone, timedelta
from zoneinfo import ZoneInfo

import requests
import firebase_admin
from firebase_admin import credentials, firestore

API_BASE = "https://api.oddsgrid.dev/v1"
MYANMAR_TZ = ZoneInfo("Asia/Yangon")

TARGET_LEAGUES = {
    "england": {"premier league", "championship"},
    "spain": {"la liga", "laliga", "primera division", "segunda division", "laliga hypermotion"},
    "italy": {"serie a", "serie b"},
    "germany": {"bundesliga", "2 bundesliga"},
    "france": {"ligue 1", "ligue 2"},
    "netherlands": {"eredivisie"},
    "portugal": {"primeira liga", "liga portugal", "liga portugal 1"},
    "scotland": {"premiership", "scottish premiership"},
    "belgium": {"pro league", "first division a", "jupiler pro league"},
    "turkey": {"super lig"},
    "greece": {"super league", "super league 1"},
    "austria": {"bundesliga"},
    "switzerland": {"super league"},
    "denmark": {"superliga"},
    "norway": {"eliteserien"},
    "sweden": {"allsvenskan"},
    "egypt": {"premier league"},
}
COUNTRY_ALIASES = {
    "england": "england", "spain": "spain", "italy": "italy",
    "germany": "germany", "france": "france", "netherlands": "netherlands",
    "holland": "netherlands", "portugal": "portugal", "scotland": "scotland",
    "belgium": "belgium", "turkey": "turkey", "turkiye": "turkey",
    "greece": "greece", "austria": "austria", "switzerland": "switzerland",
    "denmark": "denmark", "norway": "norway", "sweden": "sweden",
    "egypt": "egypt",
}

def normalize_name(value):
    value = unicodedata.normalize("NFKD", str(value or ""))
    value = "".join(ch for ch in value if not unicodedata.combining(ch))
    value = value.lower().replace("&", " and ")
    return re.sub(r"[^a-z0-9]+", " ", value).strip()

def is_target_league(league):
    country = COUNTRY_ALIASES.get(normalize_name(league.get("country")))
    name = normalize_name(league.get("name"))
    return bool(country and name in {normalize_name(x) for x in TARGET_LEAGUES[country]})

def parse_kickoff(value):
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=timezone.utc)
        return parsed.astimezone(MYANMAR_TZ)
    except (TypeError, ValueError):
        return None

def active_fixture_window(now=None):
    now = (now or datetime.now(MYANMAR_TZ)).astimezone(MYANMAR_TZ)
    if now.hour >= 12:
        fixture_day = now.date()
    elif now.hour < 6:
        fixture_day = (now - timedelta(days=1)).date()
    else:
        return None
    start = datetime.combine(fixture_day, datetime.min.time(), MYANMAR_TZ).replace(hour=12)
    return fixture_day, start, start + timedelta(hours=18)

def is_selected_league(league, visibility):
    """Mirror the app's leagueVisibility key so hidden leagues are not saved."""
    league = league or {}
    source_id = str(league.get("id") or "").strip()
    if source_id:
        key = f"id:{source_id}"
    else:
        country = str(league.get("country") or "").strip().lower()
        name = str(league.get("name") or "").strip().lower()
        key = f"name:{country}::{name}"
    return not key or visibility.get(key, True) is not False


def api_get(path, params=None):
    response = requests.get(
        f"{API_BASE}{path}",
        headers={"X-API-Key": os.environ["ODDSGRID_API_KEY"], "Accept": "application/json"},
        params=params or {},
        timeout=40,
    )
    if not response.ok:
        raise RuntimeError(f"OddsGrid {path} returned HTTP {response.status_code}: {response.text[:1000]}")
    return response.json()

def get_today_window_odds(fixture_day, start, end, league_visibility=None):
    league_visibility = league_visibility or {}
    items = []
    offset = 0
    while True:
        payload = api_get("/odds", {
            "date": fixture_day.isoformat(), "markets": "handicap,totals",
            "limit": 50, "offset": offset,
        })
        for item in payload.get("data", []):
            league = item.get("league") or {}
            if not is_target_league(league):
                continue
            if not is_selected_league(league, league_visibility):
                continue
            kickoff = parse_kickoff(item.get("kickoff"))
            status = normalize_name(item.get("status"))
            if kickoff is None or not (start <= kickoff < end):
                continue
            if kickoff <= datetime.now(MYANMAR_TZ):
                continue
            if status in {"live", "in play", "inplay", "finished", "final", "ended"}:
                continue
            items.append(item)
        next_offset = (payload.get("meta") or {}).get("next_offset")
        if next_offset is None:
            break
        next_offset = int(next_offset)
        if next_offset <= offset:
            raise RuntimeError("OddsGrid pagination did not advance; stopping safely.")
        offset = next_offset
        time.sleep(0.15)
    return items

def stable_json(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def _valid_price(outcome):
    try:
        price = float(outcome.get("price"))
        return price if price > 0 else None
    except (TypeError, ValueError, AttributeError):
        return None


def select_closest_pair(market, first_name, second_name, opposite_lines):
    """Choose the paired outcomes whose two decimal prices are closest to 2.00."""
    outcomes = market.get("outcomes") or []
    first = []
    second = []
    for outcome in outcomes:
        name = str(outcome.get("name", "")).strip().lower()
        price = _valid_price(outcome)
        try:
            line = float(outcome.get("line"))
        except (TypeError, ValueError, AttributeError):
            continue
        if price is None:
            continue
        item = {"line": line, "name": name, "price": price}
        if name == first_name:
            first.append(item)
        elif name == second_name:
            second.append(item)

    candidates = []
    for a in first:
        for b in second:
            if opposite_lines:
                lines_match = abs(a["line"] + b["line"]) < 0.000001
            else:
                lines_match = abs(a["line"] - b["line"]) < 0.000001
            if not lines_match:
                continue
            deviations = (abs(a["price"] - 2.0), abs(b["price"] - 2.0))
            candidates.append((
                max(deviations),
                sum(deviations),
                a,
                b,
            ))

    if not candidates:
        return None

    _, _, a, b = min(candidates, key=lambda item: (item[0], item[1]))
    return {
        "line": a["line"],
        first_name: {"line": a["line"], "price": a["price"]},
        second_name: {"line": b["line"], "price": b["price"]},
        "selectionRule": "both_prices_closest_to_2.00",
    }


def select_all_paired_lines(markets, market_key, first_name, second_name, opposite_lines):
    """Return every complete paired line supplied by the API, sorted by line."""
    by_line = {}
    for market in markets:
        key = str(market.get("key", "")).strip().lower()
        if key != market_key and not (market_key == "totals" and key == "total"):
            continue
        outcomes = market.get("outcomes") or []
        first = []
        second = []
        for outcome in outcomes:
            name = str(outcome.get("name", "")).strip().lower()
            price = _valid_price(outcome)
            try:
                line = float(outcome.get("line"))
            except (TypeError, ValueError, AttributeError):
                continue
            if price is None:
                continue
            entry = {"line": line, "name": name, "price": price}
            if name == first_name:
                first.append(entry)
            elif name == second_name:
                second.append(entry)

        for a in first:
            for b in second:
                matches = (
                    abs(a["line"] + b["line"]) < 0.000001
                    if opposite_lines
                    else abs(a["line"] - b["line"]) < 0.000001
                )
                if not matches:
                    continue
                pair = {
                    "line": a["line"],
                    first_name: {"line": a["line"], "price": a["price"]},
                    second_name: {"line": b["line"], "price": b["price"]},
                    "selectionRule": "best_paired_prices_for_each_api_line",
                }
                line_key = round(abs(a["line"]) if opposite_lines else a["line"], 6)
                score = (
                    max(abs(a["price"] - 2.0), abs(b["price"] - 2.0)),
                    abs(a["price"] - 2.0) + abs(b["price"] - 2.0),
                )
                previous = by_line.get(line_key)
                if previous is None or score < previous[0]:
                    by_line[line_key] = (score, pair)

    pairs = [entry[1] for entry in by_line.values()]
    return sorted(
        pairs,
        key=lambda pair: (
            abs(float(pair["line"])) if opposite_lines else float(pair["line"])
        ),
    )


def _round_to_nearest_5(value):
    """Round signed Myanmar odds units to the nearest 5."""
    import math
    if value < 0:
        return -int(math.floor(abs(value) / 5.0 + 0.5)) * 5
    return int(math.floor(value / 5.0 + 0.5)) * 5


def _normalize_myanmar_odds(prefix, units):
    """Normalize -100 notation to the equivalent next-number +100 form."""
    number = 0 if str(prefix) == "L" else int(prefix)
    units = int(units)
    while units < -100:
        number += 1
        units += 200
    return ("L" if number == 0 else str(number), units)


def _handicap_base(line):
    """Return (prefix, adjustment) for the documented Myanmar handicap scale."""
    magnitude = abs(float(line))
    whole = int(magnitude)
    fraction = round(magnitude - whole, 2)
    if fraction == 0.25:
        return ("L" if whole == 0 else str(whole), -50)
    if fraction == 0.50:
        return ("L" if whole == 0 else str(whole), -100)
    if fraction == 0.75:
        return (str(whole + 1), 50)
    if fraction == 0.0 and whole >= 1:
        return (str(whole), 0)
    raise ValueError(f"Unsupported handicap line: {line}")


def convert_handicap_to_myanmar(pair):
    """Convert the selected handicap pair using the minus-side price difference."""
    if not pair:
        return None
    home = pair.get("home") or {}
    away = pair.get("away") or {}
    try:
        home_line = float(home["line"])
        away_line = float(away["line"])
        home_price = float(home["price"])
        away_price = float(away["price"])
    except (KeyError, TypeError, ValueError):
        return None

    if abs(home_line + away_line) >= 0.000001:
        return None
    if home_line < 0:
        team, line, minus_price, plus_price = "home", home_line, home_price, away_price
    elif away_line < 0:
        team, line, minus_price, plus_price = "away", away_line, away_price, home_price
    else:
        return None

    try:
        prefix, base_units = _handicap_base(line)
    except ValueError:
        return None

    # Keep the full decimal-price difference, then round the final Myanmar
    # handicap value to the nearest 5 (e.g. -74 becomes -75).
    difference_units = int(round((minus_price - plus_price) * 100))
    final_units = _round_to_nearest_5(base_units + difference_units)
    base_prefix = prefix
    prefix, final_units = _normalize_myanmar_odds(prefix, final_units)
    if final_units > 0:
        value = f"{prefix}+{final_units}"
    elif final_units < 0:
        value = f"{prefix}{final_units}"
    else:
        value = f"{prefix}L" if prefix != "L" else "L"

    return {
        "team": team,
        "line": line,
        "minusPrice": minus_price,
        "plusPrice": plus_price,
        "base": f"{base_prefix}{'+' if base_units > 0 else ''}{base_units}" if base_units else f"{base_prefix}L",
        "priceDifference": difference_units,
        "myanmarOdds": value,
        "rounding": "nearest_5",
    }


def _totals_base(line):
    """Return normalized Myanmar totals base as (prefix, signed units)."""
    value = float(line)
    whole = int(value)
    fraction = round(value - whole, 2)
    if fraction == 0.0:
        return (str(whole), 0)
    if fraction == 0.25:
        return (str(whole), -50)
    if fraction == 0.50:
        # Keep the original display form (e.g. 2-100); normalize only
        # if the price adjustment moves the final value below -100.
        return (str(whole), -100)
    if fraction == 0.75:
        return (str(whole + 1), 50)
    raise ValueError(f"Unsupported totals line: {line}")


def convert_totals_to_myanmar(pair):
    """Convert selected Over/Under prices using Over minus Under."""
    if not pair:
        return None
    over = pair.get("over") or {}
    under = pair.get("under") or {}
    try:
        over_line = float(over["line"])
        under_line = float(under["line"])
        over_price = float(over["price"])
        under_price = float(under["price"])
    except (KeyError, TypeError, ValueError):
        return None

    if abs(over_line - under_line) >= 0.000001:
        return None
    try:
        prefix, base_units = _totals_base(over_line)
    except ValueError:
        return None

    # Myanmar totals use the inverse Over-minus-Under price difference:
    # Over 2.02 / Under 1.84 on line 3 displays 3-20.
    difference_units = int(round((under_price - over_price) * 100))
    final_units = _round_to_nearest_5(base_units + difference_units)
    base_prefix = prefix
    prefix, final_units = _normalize_myanmar_odds(prefix, final_units)
    if final_units > 0:
        value = f"{prefix}+{final_units}"
    elif final_units < 0:
        value = f"{prefix}{final_units}"
    else:
        value = f"{prefix}L"

    return {
        "line": over_line,
        "overPrice": over_price,
        "underPrice": under_price,
        "base": f"{base_prefix}+{base_units}" if base_units > 0 else (f"{base_prefix}{base_units}" if base_units < 0 else f"{base_prefix}L"),
        "priceDifference": difference_units,
        "myanmarOdds": value,
        "rounding": "nearest_5",
    }


def select_markets(markets):
    """Read every API line, then retain only the complete pair closest to 2.00."""
    selected = {}
    handicap_lines = select_all_paired_lines(
        markets, "handicap", "home", "away", True
    )
    totals_lines = select_all_paired_lines(
        markets, "totals", "over", "under", False
    )

    # Keep only the best paired line to reduce Firestore storage.
    # A pair must come from the same handicap/total line on both sides.
    if handicap_lines:
        selected["handicap"] = select_closest_pair_from_pairs(handicap_lines)
    if totals_lines:
        selected["totals"] = select_closest_pair_from_pairs(totals_lines)
    return selected


def select_closest_pair_from_pairs(pairs):
    """Choose the complete pair with both prices closest to decimal 2.00."""
    if not pairs:
        return None
    def score(pair):
        prices = [
            float((pair.get("home") or pair.get("over") or {}).get("price")),
            float((pair.get("away") or pair.get("under") or {}).get("price")),
        ]
        deviations = [abs(price - 2.0) for price in prices]
        return max(deviations), sum(deviations)
    return min(pairs, key=score)

def main():
    api_key = os.environ.get("ODDSGRID_API_KEY")
    service_json = os.environ.get("FIREBASE_SERVICE_ACCOUNT")
    if not api_key:
        raise RuntimeError("Missing GitHub Secret: ODDSGRID_API_KEY")
    if not service_json:
        raise RuntimeError("Missing GitHub Secret: FIREBASE_SERVICE_ACCOUNT")

    window = active_fixture_window()
    if window is None:
        now = datetime.now(MYANMAR_TZ)
        print(f"Outside Today Fixtures window ({now:%H:%M} Myanmar time); no odds request made.")
        return
    fixture_day, window_start, window_end = window
    print(f"Fixture day {fixture_day}: {window_start:%Y-%m-%d %H:%M} to {window_end:%Y-%m-%d %H:%M} Myanmar time")

    service_info = json.loads(service_json)
    if service_info.get("project_id") != "great-football-apk":
        raise RuntimeError("Firebase service account must belong to project great-football-apk")
    if not firebase_admin._apps:
        firebase_admin.initialize_app(credentials.Certificate(service_info), {"projectId": "great-football-apk"})
    db = firestore.client()
    config_snapshot = db.collection("app_config").document("main").get()
    config_data = config_snapshot.to_dict() if config_snapshot.exists else {}
    league_visibility = config_data.get("leagueVisibility") or {}
    if not isinstance(league_visibility, dict):
        league_visibility = {}

    odds_events = get_today_window_odds(
        fixture_day, window_start, window_end, league_visibility
    )
    print(f"Eligible pre-match events in the fixed league list: {len(odds_events)}")

    total_saved = 0
    batch = db.batch()
    batch_count = 0
    for item in odds_events:
        event_id = item.get("id")
        if not event_id:
            continue
        kickoff = parse_kickoff(item.get("kickoff"))
        status = normalize_name(item.get("status"))
        if kickoff is None or kickoff <= datetime.now(MYANMAR_TZ) or status in {"live", "in play", "inplay", "finished", "final", "ended"}:
            print(f"Skip live/started event: {event_id}")
            continue

        markets = [
            market for market in (item.get("markets") or [])
            if normalize_name(market.get("key")) in {"handicap", "total", "totals"}
        ]
        selected_markets = select_markets(markets)
        selected_markets["handicapMyanmar"] = convert_handicap_to_myanmar(selected_markets.get("handicap"))
        selected_markets["totalsMyanmar"] = convert_totals_to_myanmar(selected_markets.get("totals"))

        doc_ref = db.collection("odds_matches").document(str(event_id))
        old_snapshot = doc_ref.get()
        old_data = old_snapshot.to_dict() if old_snapshot.exists else {}
        old_markets = old_data.get("markets")
        record = {
            "eventId": str(event_id), "league": item.get("league") or {},
            "home": item.get("home"), "away": item.get("away"),
            "kickoff": item.get("kickoff"), "status": item.get("status"),
            "markets": markets, "selectedMarkets": selected_markets,
            "marketsAvailable": item.get("markets_available", []),
            "sourceUpdatedAt": item.get("updated_at"),
            "fixtureDayMyanmar": fixture_day.isoformat(),
            "updatedAt": firestore.SERVER_TIMESTAMP,
        }
        batch.set(doc_ref, record, merge=True)
        if old_markets is None or stable_json(old_markets) != stable_json(markets):
            history_id = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
            batch.set(doc_ref.collection("history").document(history_id), {
                "markets": markets, "selectedMarkets": selected_markets,
                "sourceUpdatedAt": item.get("updated_at"),
                "capturedAt": firestore.SERVER_TIMESTAMP,
            })
        total_saved += 1
        batch_count += 1
        if batch_count >= 400:
            batch.commit()
            batch = db.batch()
            batch_count = 0

    if batch_count:
        batch.commit()
    print(f"SUCCESS: updated {total_saved} Today Fixtures match documents.")

if __name__ == "__main__":
    main()
