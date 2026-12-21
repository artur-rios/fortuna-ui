/// The routes only a local copy's core serves (`/api/replica/...`), listed by
/// hand.
///
/// The core's header documents them in comments, not in the `FORTUNA_ROUTE`
/// form the route generator reads, so `fortuna_routes.dart` does not hold them.
/// They are the contract's section 4 rows. The vendored header declares every
/// symbol, and a test reads it to keep this list honest.
library;

import 'core_route.dart';
import 'fortuna_routes.dart';

/// The 17 routes of a local copy.
const replicaRoutes = <CoreRoute>[
  CoreRoute('GET', '/api/replica', 'fortuna_replica_state'),
  CoreRoute('POST', '/api/replica/start', 'fortuna_replica_start'),
  CoreRoute('POST', '/api/replica/open', 'fortuna_replica_open'),
  CoreRoute('GET', '/api/replica/outbox', 'fortuna_replica_outbox'),
  CoreRoute('POST', '/api/replica/changes', 'fortuna_replica_changes'),
  CoreRoute('POST', '/api/replica/records', 'fortuna_replica_records'),
  CoreRoute(
    'POST',
    '/api/replica/outbox/{sequence}/settle',
    'fortuna_replica_settle',
  ),
  CoreRoute(
    'POST',
    '/api/replica/outbox/{sequence}/refuse',
    'fortuna_replica_refuse',
  ),
  CoreRoute('GET', '/api/replica/conflicts', 'fortuna_replica_conflicts'),
  CoreRoute('DELETE', '/api/replica/conflicts/{id}', 'fortuna_replica_discard'),
  CoreRoute(
    'PUT',
    '/api/replica/conflicts/{id}',
    'fortuna_replica_conflict_refused',
  ),
  CoreRoute(
    'POST',
    '/api/replica/conflicts/{id}/settle',
    'fortuna_replica_conflict_settle',
  ),
  CoreRoute(
    'GET',
    '/api/replica/attachments/missing',
    'fortuna_replica_attachments_missing',
  ),
  CoreRoute(
    'PUT',
    '/api/replica/attachments/{id}/content',
    'fortuna_replica_attachment_content',
  ),
  CoreRoute('POST', '/api/replica/end', 'fortuna_replica_end'),
  CoreRoute('POST', '/api/replica/forget', 'fortuna_replica_forget'),
  CoreRoute('GET', '/api/replica/vacancy', 'fortuna_replica_vacancy'),
];

/// Every route a core serves: the API's, then the local copy's.
const allCoreRoutes = <CoreRoute>[...coreRoutes, ...replicaRoutes];
