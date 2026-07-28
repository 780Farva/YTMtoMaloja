validate_date() {
  date -d "$1" >/dev/null 2>&1 || echo "must be a valid date (anything GNU 'date -d' can parse, e.g. '2025-01-01', '3 days ago')"
}
