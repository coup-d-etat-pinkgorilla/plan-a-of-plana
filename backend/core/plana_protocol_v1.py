"""Read-only Plana asset status on the local protocol-1 envelope."""
METHODS=frozenset({'plana.assets.status'})


class PlanaProtocolV1:
    def __init__(self,service):self.service=service

    @staticmethod
    def response(request,payload):
        return {'protocol':1,'type':'response','id':request['id'],'method':request['method'],'payload':payload}

    def handle(self,request):
        if not isinstance(request.get('payload'),dict) or request['payload']:
            return self.response(request,{'error':{'code':'invalid_payload','message':'Plana status requires an empty payload','details':{}}})
        if self.service is None:
            return self.response(request,{'error':{'code':'plana_unavailable','message':'Plana asset status is unavailable','details':{}}})
        try:return self.response(request,self.service.status())
        except (OSError,ValueError,KeyError,TypeError):
            return self.response(request,{'error':{'code':'plana_unavailable','message':'Plana asset status could not be read','details':{}}})
