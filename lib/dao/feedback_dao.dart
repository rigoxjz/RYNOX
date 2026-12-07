import 'package:url_launcher/url_launcher.dart';

import 'update_dao.dart';

enum FeedbackType {
  recomendacion('recomendacion', 'Recomendación'),
  error('error', 'Reporte de error');

  final String key;
  final String label;
  const FeedbackType(this.key, this.label);
}

/// Opens a pre-filled GitHub issue in the Rynox repository. Nothing is sent
/// by the app itself; the user reviews and submits it from GitHub.
/// The email typed in the form is NOT included (issues are public).
class FeedbackDao {
  static Future<String> submit({
    required FeedbackType tipo,
    required String correo,
    required String comentario,
  }) async {
    final uri = Uri.https('github.com', '/${UpdateDao.githubRepo}/issues/new', {
      'title': '[${tipo.label}] ',
      'body': '${comentario.trim()}\n\n---\nVersión: ${UpdateDao.currentVersion}',
    });
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) {
      throw Exception('No se pudo abrir GitHub. Intenta de nuevo.');
    }
    return 'Se abrió GitHub con tu mensaje. Envíalo desde ahí para que lo vea el equipo.';
  }
}
