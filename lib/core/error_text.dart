import '../repositories/omada_repository.dart';
import '../services/omada/omada_exception.dart';

/// User-facing text for any error surfaced by the Omada layer.
String describeError(Object error) {
  if (error is OmadaException) return error.friendlyMessage;
  if (error is NotConfiguredException) return error.message;
  return error.toString();
}
