import json
import os
import time
from collections import defaultdict
from datetime import datetime, timezone

import requests
import firebase_admin
from firebase_admin import credentials, firestore

API_BASE = "https://api.oddsgrid.dev/v1"
EUROPEAN_COUNTRIES = {
    "england", "spain", "italy", "germany", "france", "netherlands",
    "portugal", "belgium", "scotland", "turkey", "türkiye", "turkiye",
    "greece", "austria", "switzerland", "denmark", "norway", "sweden",
    "poland", "czechia", "czech republic", "croatia", "serbia", "ukraine",
    "romania", "cyprus", "ireland", "finland", "iceland", "slovakia",
    "slovenia", "hungary", "bulgaria", "wales", "northern ireland",
}

def api_get(path, params=None):
    key = os.environ["ODDSGRID_API_KEY"]
    response = requests.get(
        f"{API_BASE}{path}",
        headers={"X-API-Key": key, "Accept": "application/json"},
        params=params or {},
        timeout=40,
    )
    if not response.ok:
        raise RuntimeError(
            f"OddsGrid {path} returned HTTP {response.status_code}: "
            f"{response.text[:1000]}"
        )
    return response.json()

def get_upcoming_events():
    events = []
    offset = 0
    while True:
        payload = api_get("/events", {
            "status": "scheduled",
            "limit": 500,
            "offset": offset,
        })
        events.extend(payload.get("data", []))
        next_offset = (payload.get("meta") or {}).get("next_offset")
        if next_offset is None:
            break
        offset = int(next_offset)
    return events

def choose_european_leagues(events):
    grouped = defaultdict(list)
    names = {}
    for event in events:
        league = event.get("league") or {}
        league_id = league.get("id")
        country = str(league.get("country", "")).strip().lower()
        if league_id and country in EUROPEAN_COUNTRIES:
            grouped[league_id].append(event)
            names[league_id] = f'{league.get("name", "Unknown")} ({league.get("country", "")})'

    ranked = sorted(
        grouped,
        key=lambda league_id: (-len(grouped[league_id]), names[league_id].lower())
    )
    selected = ranked[:20]
    print("Selected European leagues (up to 20):")
    for league_id in selected:
        print(f" - {names[league_id]}: {len(grouped[league_id])} upcoming matches")
    chosen_events = [
        event
        for league_id in selected
        for event in grouped[league_id]
    ]
    return chosen_events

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

    difference_units = int(round((over_price - under_price) * 100))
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
    selected = {}
    handicap_lines = select_all_paired_lines(
        markets, "handicap", "home", "away", True
    )
    totals_lines = select_all_paired_lines(
        markets, "totals", "over", "under", False
    )

    # Keep the legacy single-pair fields for existing app compatibility.
    if handicap_lines:
        selected["handicapLines"] = handicap_lines
        selected["handicap"] = select_closest_pair_from_pairs(handicap_lines)
    if totals_lines:
        selected["totalsLines"] = totals_lines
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

    service_info = json.loads(service_json)
    if service_info.get("project_id") != "great-football-apk":
        raise RuntimeError(
            "Firebase service account must belong to project great-football-apk"
        )

    if not firebase_admin._apps:
        firebase_admin.initialize_app(
            credentials.Certificate(service_info),
            {"projectId": "great-football-apk"},
        )
    db = firestore.client()

    events = get_upcoming_events()
    selected_events = choose_european_leagues(events)
    print(f"Upcoming events from selected leagues: {len(selected_events)}")

    total_saved = 0
    for start in range(0, len(selected_events), 20):
        batch_events = selected_events[start:start + 20]
        event_ids = [event["id"] for event in batch_events if event.get("id")]
        if not event_ids:
            continue

        payload = api_get("/odds", {
            "event_id": ",".join(event_ids),
            "markets": "handicap,totals",
        })
        odds_events = payload.get("data", [])
        generated_at = (payload.get("meta") or {}).get("generated_at")
        batch = db.batch()

        for item in odds_events:
            event_id = item.get("id")
            if not event_id:
                continue

            markets = [
                market for market in (item.get("markets") or [])
                if str(market.get("key", "")).strip().lower()
                in ("handicap", "total", "totals")
            ]
            selected_markets = select_markets(markets)
            selected_markets["handicapMyanmar"] = convert_handicap_to_myanmar(
                selected_markets.get("handicap")
            )
            selected_markets["totalsMyanmar"] = convert_totals_to_myanmar(
                selected_markets.get("totals")
            )
            selected_markets["handicapLinesMyanmar"] = [
                converted for pair in selected_markets.get("handicapLines", [])
                if (converted := {
                    "pair": pair,
                    "myanmar": convert_handicap_to_myanmar(pair),
                })["myanmar"] is not None
            ]
            selected_markets["totalsLinesMyanmar"] = [
                converted for pair in selected_markets.get("totalsLines", [])
                if (converted := {
                    "pair": pair,
                    "myanmar": convert_totals_to_myanmar(pair),
                })["myanmar"] is not None
            ]
            doc_ref = db.collection("odds_matches").document(event_id)
            old_snapshot = doc_ref.get()
            old_data = old_snapshot.to_dict() if old_snapshot.exists else {}
            old_markets = old_data.get("markets")

            record = {
                "eventId": event_id,
                "league": item.get("league") or {},
                "home": item.get("home"),
                "away": item.get("away"),
                "kickoff": item.get("kickoff"),
                "status": item.get("status"),
                "markets": markets,
                "selectedMarkets": selected_markets,
                "marketsAvailable": item.get("markets_available", []),
                "sourceUpdatedAt": item.get("updated_at"),
                "sourceGeneratedAt": generated_at,
                "updatedAt": firestore.SERVER_TIMESTAMP,
            }
            batch.set(doc_ref, record, merge=True)

            if old_markets is None or stable_json(old_markets) != stable_json(markets):
                history_id = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
                history_ref = doc_ref.collection("history").document(history_id)
                batch.set(history_ref, {
                    "markets": markets,
                    "selectedMarkets": selected_markets,
                    "sourceUpdatedAt": item.get("updated_at"),
                    "sourceGeneratedAt": generated_at,
                    "capturedAt": firestore.SERVER_TIMESTAMP,
                })

            total_saved += 1

        batch.commit()
        print(f"Saved odds batch {start // 20 + 1}: {len(odds_events)} matches")
        time.sleep(0.2)

    print(f"SUCCESS: updated {total_saved} match documents in Firestore.")

if __name__ == "__main__":
    main()
