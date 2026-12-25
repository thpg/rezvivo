"""Exercise the real cycling clock while the FIT simulation records replay snapshots."""
import argparse
import json
from pathlib import Path
import tempfile
import time

from McpHarness import GPULock, GameSession, write_sim_fit
from RideRecoveryFocusMcpTest import NativeUI, wait_for


def power(second):
    return 385 if 6 <= second < 22 else 153


def sample(app):
    anim = app.call('bike.anim_debug')['anim']
    motion = anim['motion']
    face = anim['face']
    return dict(t=anim['accum_time'], rpm=motion['breaths_per_minute'],
                phase=motion['breath_phase'], load=motion['breath_load'],
                effort=motion['effort'], jaw=face['jaw'], smile=face['smile'],
                strain=face['strain'], visible=face['visibility'], manual=face['manual'])


def check_replay(app):
    # A replay read must leave breathing where the cyclist put it. Reading
    # the pedestrian clock here used to reset it on every checkpoint.
    def at(t):
        app.call('sim.seek', sec=t)
        return sample(app)

    a = at(16)
    at(5)
    b = at(16)
    assert a['load'] > 1 and a['effort'] > 1.4, a
    for field in ('t', 'phase', 'load', 'rpm', 'effort', 'jaw', 'smile', 'strain'):
        assert abs(a[field] - b[field]) < 1e-5, (field, a, b)
    return [a, b]


def check_ride(rows):
    assert not any(x['manual'] for x in rows)
    easy = [x for x in rows if 3 < x['t'] < 6]
    hard = [x for x in rows if 15 < x['t'] < 22]
    easing = [x for x in rows if 24 < x['t'] < 27 and x['visible'] > .95]
    recovery = [x for x in rows if x['t'] > 30]
    assert easy and len(hard) >= 5 and recovery
    assert min(x['effort'] for x in hard) > 1.4
    assert min(x['rpm'] for x in hard) > max(x['rpm'] for x in easy) + 10
    assert min(x['load'] for x in hard) > 1
    assert max(x['rpm'] for x in recovery) < min(x['rpm'] for x in hard)
    close = [x for x in hard if x['visible'] > .95]
    assert len(close) >= 4
    assert max(x['jaw'] for x in close) > .2
    assert max(x['jaw'] for x in close) - min(x['jaw'] for x in close) > .035
    assert max(x['smile'] for x in close) < .31
    # A power drop is quicker than the return to nasal breathing.
    assert easing and max(x['effort'] for x in easing) < .85, easing
    assert min(x['load'] for x in easing) > 1.15, easing
    assert max(x['jaw'] for x in easing) > .14, easing
    assert max(x['smile'] for x in easing) < .4, easing


def run(app, out):
    fit = app.out/'effort.fit'
    write_sim_fit(fit, seconds=300, watts=power)
    app.setting('AudioMaster', 0)
    app.setting('SimulationFitPath', str(fit))
    app.setting('SimulationUseRoute', False)
    app.setting('SimulationEnabled', True)
    NativeUI(app).click('QuickRide')
    wait_for(lambda: app.call('perf.state'),
             lambda s: s.get('active') and s.get('prep_done'), 480, 'ride ready')
    app.call('sim.play')
    app.call('ride.start')
    wait_for(lambda: app.call('sim.info'), lambda s: s.get('position_sec', 0) > .3,
             25, 'active FIT simulation')
    app.call('camera.chase', active=True, distance=-1.52, height=1.30, side=.08, aim_height=1.40)
    report = {'samples': []}
    try:
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline:
            row = sample(app)
            report['samples'].append(row)
            if row['t'] >= 32:
                break
            time.sleep(.12)
        app.call('sim.pause')
        wait_for(lambda: app.call('sim.info'), lambda s: s['paused'])
        frozen = sample(app)
        time.sleep(.25)
        assert sample(app)['phase'] == frozen['phase']
        check_ride(report['samples'])
        report['replay'] = check_replay(app)
        print('PASS automatic cycling breath, sprint, recovery, pause and repeated rewind')
    finally:
        (out/'breathing.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
        app.call('ride.stop_full')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--game', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    out = (args.output or Path(tempfile.mkdtemp(prefix='rezvivo-breath-'))).absolute().resolve()
    app = GameSession(args.game.resolve(), out/'profile', {'fps_limit': 36, 'msaa': 0})
    (app.out/'accounts/0/experience.json').write_text(json.dumps({
        'rider': {'nickname': 'REZVIVO', 'weight': 74, 'ftp': 235}}), encoding='utf-8')
    app.env.update(REZVIVO_TEST_HIDDEN='1', REZVIVO_OFFLINE='1', REZVIVO_TEST_BOT_SEED='3')
    with GPULock(), app:
        run(app, out)


if __name__ == '__main__':
    main()
