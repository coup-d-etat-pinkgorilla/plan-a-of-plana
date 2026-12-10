"""Pure JSONL trust boundary; importing it never loads user data or metadata."""

ENVELOPE_KEYS = frozenset({'protocol','id','type','method','payload'})

_DISCOVERY_METHODS = frozenset({
    'scanner.target.list', 'scanner.recognition.status', 'assets.prepare.status', 'plana.assets.status',
})


def is_discovery_read(request):
    """Only these empty-payload runtime checks can run alongside account reads."""
    return request['method'] in _DISCOVERY_METHODS and not request['payload']


# Gate 25-d B2 (MMC, CM 2026-12-08 23:15): reads of the tables loaded once at process start (warm_backend_data). They
# change no state, so they answer at once instead of queueing behind a slow discovery read (12-08 21:03: the student
# list waited over 10 s behind assets.prepare.status while assets were being prepared).
_STATIC_READ_METHODS = frozenset({'planning.student.catalog', 'planning.inventory.catalog'})


def is_static_read(request):
    """Only these empty-payload catalog reads pass the FIFO barrier and the native-work lock, like account reads."""
    return request['method'] in _STATIC_READ_METHODS and not request['payload']


# Gate 26 I-T1 (MMC, CM 2026-12-10 01:30): the plan read answers beside a slow discovery read, like the state read.
# 12-10 00:42 (user, 0.99.3): opening the inventory tab right after the app connected, repository.plan.get waited for
# the app's connect-time scanner.recognition.status (still checking the prepared files) and, as a FIFO barrier, held
# the catalog and profile reads sent after it past the app's 10 s deadline.
_PROFILE_READ_METHODS = frozenset({'repository.state.get', 'repository.plan.get'})


def is_account_read(request):
    method, payload = request['method'], request['payload']
    if method in {'repository.profile.list', 'repository.profile.current'}:
        return not payload
    return (method in _PROFILE_READ_METHODS and set(payload) == {'profile_id'}
            and isinstance(payload['profile_id'], str) and bool(payload['profile_id']))


def trusted_request(message):
    # Preserve PlanningProtocolV1's established envelope acceptance exactly.
    if not isinstance(message,dict) or set(message)!=ENVELOPE_KEYS:
        return None
    if message.get('protocol')!=1 or message.get('type')!='request':
        return None
    if not isinstance(message.get('id'),str) or not message['id']:
        return None
    if not isinstance(message.get('method'),str) or not message['method']:
        return None
    if not isinstance(message.get('payload'),dict):
        return None
    return message
