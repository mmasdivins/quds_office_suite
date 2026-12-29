import 'studio_web_data_store.dart';

StudioWebDataStore createStudioMarkerStore() =>
    createDefaultStudioWebDataStore();

/// A page has one thread.
const studioMarkerWorkers = 0;
