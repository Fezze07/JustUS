// =============================================================================
// ResultWrapper - Error handling wrapper for API calls
// Dart equivalent of ResultWrapper.kt
// =============================================================================

sealed class ResultWrapper<T> {
  const ResultWrapper();
}

class Success<T> extends ResultWrapper<T> {
  final T value;
  const Success(this.value);
}

class GenericError<T> extends ResultWrapper<T> {
  final int? code;
  final String? message;
  final dynamic details;
  final Duration? retryAfter;
  const GenericError({
    this.code,
    this.message,
    this.details,
    this.retryAfter,
  });
}

class NetworkError<T> extends ResultWrapper<T> {
  final String? message;
  const NetworkError({this.message});
}
