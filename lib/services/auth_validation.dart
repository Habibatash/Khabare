bool isValidEmailOtp(String value) {
  return RegExp(r'^(?:[0-9]{6}|[0-9]{8})$').hasMatch(value.trim());
}

bool isValidProfileSearchQuery(String value) {
  return value.trim().length >= 3;
}
