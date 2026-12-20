import json
import sys
from radio_service import run_json

try:
    sys.stdin.reconfigure(encoding='utf-8')
    sys.stdout.reconfigure(encoding='utf-8')
    print(run_json(sys.stdin.read()))
except Exception as error:
    sys.stderr.reconfigure(encoding='utf-8')
    print(json.dumps({'error': str(error)}, ensure_ascii=False), file=sys.stderr)
    sys.exit(1)
