validate_integer() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]] || echo "must be a positive integer"
}
