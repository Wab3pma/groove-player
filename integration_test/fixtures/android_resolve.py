import os
import sys

project = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
sys.path.insert(0, os.path.join(project, 'android', 'app', 'src', 'main', 'python'))
import volnaya_ytdlp_bridge

print(volnaya_ytdlp_bridge.execute('resolve', sys.argv[1], '', 1, 20, sys.argv[2]))
