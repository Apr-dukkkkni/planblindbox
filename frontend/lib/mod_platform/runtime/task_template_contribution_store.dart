/// In-memory, owner-scoped projection of task templates activated by the
/// TaskTemplateConsumer. It is a display/discovery cache, never an authority:
/// opening a template still reloads and revalidates the package from disk.
class TaskTemplateContributionStore {
  final Map<String, _TaskTemplateContribution> _contributions = {};

  void activate({
    required int ownerId,
    required String installationId,
    required String modId,
    required String modName,
    required String publisherId,
    required String version,
    required String effectiveProfile,
    required List<Map<String, dynamic>> templates,
  }) {
    final key = _key(ownerId, installationId);
    _contributions[key] = _TaskTemplateContribution(
      ownerId: ownerId,
      installationId: installationId,
      modId: modId,
      modName: modName,
      publisherId: publisherId,
      version: version,
      effectiveProfile: effectiveProfile,
      templates: templates,
    );
  }

  void deactivate({required int ownerId, required String installationId}) {
    _contributions.remove(_key(ownerId, installationId));
  }

  bool contains({required int ownerId, required String installationId}) =>
      _contributions.containsKey(_key(ownerId, installationId));

  List<Map<String, dynamic>> listForOwner(int ownerId) {
    final result = <Map<String, dynamic>>[];
    for (final contribution in _contributions.values) {
      if (contribution.ownerId != ownerId) continue;
      for (var index = 0; index < contribution.templates.length; index++) {
        result.add({
          ...contribution.templates[index],
          'templateIndex': index,
          'modId': contribution.modId,
          'modName': contribution.modName,
          'installationId': contribution.installationId,
          'version': contribution.version,
          'publisherId': contribution.publisherId,
          'effectiveProfile': contribution.effectiveProfile,
        });
      }
    }
    return List<Map<String, dynamic>>.unmodifiable(
      result.map((item) => Map<String, dynamic>.unmodifiable(item)),
    );
  }

  void deactivateOwner(int ownerId) {
    _contributions.removeWhere(
      (_, contribution) => contribution.ownerId == ownerId,
    );
  }

  static String _key(int ownerId, String installationId) =>
      '$ownerId::$installationId';
}

class _TaskTemplateContribution {
  _TaskTemplateContribution({
    required this.ownerId,
    required this.installationId,
    required this.modId,
    required this.modName,
    required this.publisherId,
    required this.version,
    required this.effectiveProfile,
    required List<Map<String, dynamic>> templates,
  }) : templates = List<Map<String, dynamic>>.unmodifiable(
         templates.map((item) => Map<String, dynamic>.unmodifiable(item)),
       );

  final int ownerId;
  final String installationId;
  final String modId;
  final String modName;
  final String publisherId;
  final String version;
  final String effectiveProfile;
  final List<Map<String, dynamic>> templates;
}
