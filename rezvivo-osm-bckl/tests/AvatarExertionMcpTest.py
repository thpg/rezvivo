"""Explicit visual exertion regression through the editor, never a startup check.

Captures both heads with fixed breathing/blink phase. Checks that the manual
expression and automatic load use the same geometry AND skin shader, and that
turning back to recovery removes the expression without reloading the model.
"""
from pathlib import Path
import argparse
import json

import numpy as np
from PIL import Image
from McpHarness import GameSession, GPULock

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--label', default='after')
parser.add_argument('--quick', action='store_true')
parser.add_argument('--editor', type=Path, default=ROOT/'avatareditor')
parser.add_argument('--out', type=Path)
parser.add_argument('--assets', type=Path, default=ROOT/'rezvivo-osm-bckl/data/avatars')
args = parser.parse_args()
out = (args.out or ROOT/'rezvivo-osm-bckl/tests/artifacts/avatar-exertion-20260929'/args.label).resolve()
out.mkdir(parents=True, exist_ok=True)
report = []

with GPULock(), GameSession(args.editor.resolve(), out/'profile', executable='avatareditor.exe') as app:
    for sex, height in [('MEN', 1.66), ('FEM', 1.66*1.7/1.8)]:
        app.call('avatar.open', path=str(args.assets/f'{sex}.glb'))
        app.call('avatar.equipment', slot='helmet', enabled=False)
        app.call('avatar.hair', style='bald')
        app.call('avatar.tpose')
        views = [('front', 0, .55)]
        if not args.quick:
            views += [('three-quarter', 40, .65), ('profile', 90, .65), ('rear', 180, .65)]
        for view, yaw, distance in views:
            app.call('avatar.look', yaw_deg=yaw, dist=distance, look_y=height)
            # Face visibility is sampled during drawing and expires after
            # 300 ms. Force a frame at the new camera, including in a hidden
            # viewport that receives no idle redraws.
            app.call('avatar.screenshot', path=str(out/'camera-warmup.png'))
            paths = []
            for label, effort, load in [('rest', 0, 0), ('ftp', 1, 1), ('hard', 1.5, 1.4), ('restored', 0, 0)]:
                state = app.call('avatar.face', manual=False, frozen=True, time=0,
                                 effort=effort, breath_phase=.25, breath_load=load)
                path = out/f'{sex}-{view}-{label}.png'
                app.call('avatar.screenshot', path=str(path)); paths.append(path)
                assert state['valid'], state
                if view == 'rear':
                    assert all(state[key] == 0 for key in ('visibility','jaw','smile','strain')), state
                elif label in ('rest', 'restored'):
                    assert .31 < state['smile'] < .46 and state['strain'] == 0, state
                    assert state['jaw'] == 0 and state['relaxed_lips'] > .98, state
                elif label == 'ftp':
                    assert .28 < state['smile'] < .39 and .09 < state['strain'] < .23, state
                    assert 0 < state['jaw'] < .01, state
                else:
                    assert state['visibility'] > .9 and state['strain'] > .36, state
                    assert .12 < state['smile'] < .26 and state['jaw'] > .30, state
                report.append(dict(sex=sex, view=view, load=label, face=state))
                if label == 'hard' and view == 'front':
                    app.call('avatar.face', manual=True, frozen=True, time=0, effort=0, breath_load=0,
                             jaw=state['jaw'], smile=state['smile'], strain=state['strain'])
                    manual = out/f'{sex}-manual.png'
                    app.call('avatar.screenshot', path=str(manual))
                    a, b = [np.asarray(Image.open(p)).astype(float) for p in (path, manual)]
                    difference = float(np.abs(a-b).mean())
                    assert difference < .05, (sex, 'manual/auto mismatch', difference)
                    report.append(dict(sex=sex, manual_auto_image_difference=difference))
            a, b = [np.asarray(Image.open(p)).astype(float) for p in (paths[0], paths[-1])]
            assert np.abs(a-b).mean() < .05, (sex, view, 'expression did not reset')
            print(sex, view, 'EXERTION_OK', flush=True)
            if view == 'front':
                for label, phase in [('half', 1.80), ('closed', 1.85)]:
                    state=app.call('avatar.face',manual=True,frozen=True,time=phase,jaw=0,smile=0,strain=0)
                    assert state.get('geometric_eyes') and state['blink']>.45,state
                    app.call('avatar.screenshot',path=str(out/f'{sex}-blink-{label}.png'))
                    report.append(dict(sex=sex,blink=label,face=state))
(out/'report.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
