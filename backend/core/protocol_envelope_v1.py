"""Pure JSONL trust boundary; importing it never loads user data or metadata."""

ENVELOPE_KEYS = frozenset({'protocol','id','type','method','payload'})

_DISCOVERY_METHODS = frozenset({
    'scanner.target.list', 'scanner.recognition.status', 'assets.prepare.status', 'plana.assets.status',
})


def is_discovery_read(request):
    """Only these empty-payload runtime checks can run alongside account reads."""
    return request['method'] in _DISCOVERY_METHODS and not request['payload']


def is_account_read(request):
    method, payload = request['method'], request['payload']
    if method in {'repository.profile.list', 'repository.profile.current'}:
        return not payload
    return (method == 'repository.state.get' and set(payload) == {'profile_id'}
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
