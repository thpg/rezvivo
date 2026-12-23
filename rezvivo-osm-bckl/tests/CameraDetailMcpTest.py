# Native ride controls, moving camera shots and warm-up with animated shadows.
import argparse
import json
import math
from pathlib import Path
import tempfile
import time

from AnimeStyleMcpTest import save, shader_counts
from McpHarness import GameSession, GPULock, write_sim_fit
from MenuFlowMcpTest import resize
from RideRecoveryFocusMcpTest import NativeUI, wait_for


SHOTS = dict(Follow=0, Aerial=1, Front=3, Crane=12, RideBy=13,
             Portrait=14, Wheel=15, Spectator=16, Dog=17)


def exercise_streaming(app, case, out, choose, state, snap, samples):
    # This fixture starts beside a map seam. Identical offline route and FIT,
    # only the available o3dt tiles differ. Do not edit the user's tile cache.
    def pause():
        app.call('sim.pause')
        wait_for(lambda: app.call('sim.info'), lambda s: s['paused'])

    def request(name, expected, blocked=False):
        still = app.call('sim.info')['position_sec']
        started = time.monotonic()
        choose(name)
        while True:
            s = state()
            row = samples[-1]
            row.update(request=name, elapsed_s=round(time.monotonic() - started, 3))
            if blocked:
                assert s['cinematic_mode'] == SHOTS[expected], row
                assert s['cinematic_pending'] == SHOTS[name], row
                if row['elapsed_s'] >= 5:
                    assert 'TOsm3dStreamingMap' in row['world_pending'], row
                    assert row['actors_ready'] and row['resources_ready'], row
                    break
            elif s['cinematic_mode'] == SHOTS[expected] and s['cinematic_pending'] < 0:
                break
            assert row['elapsed_s'] < 15, row
            time.sleep(.075)
        assert abs(app.call('sim.info')['position_sec']-still) < .01
        snap(name)
        if blocked:
            snap('pending-'+name, panel=True)
        return row

    app.call('perf.set', tree_season=.75, persist=False)
    time.sleep(2.4)
    assert abs(app.call('perf.state')['tree_season']-.75) < .05
    assert state()['cinematic_mode'] == SHOTS['Follow']
    snap('start')
    before = shader_counts(app)
    try:
        if case == 'near':
            request('Crane', 'Follow', blocked=True)
        else:
            start = request('Crane', 'Crane')
            app.call('sim.play')
            for age in (2, 4.5, 6.6, 9):
                finish = wait_for(state, lambda s: s['cinematic_mode'] == SHOTS['Crane']
                                  and s['camera_shot_age'] >= age, 30, 'rise')
                snap('rise-' + str(age))
            pause()
            gain = (finish['viewport_pos'][1] - finish['avatar_pos'][1] -
                    start['viewport_pos'][1] + start['avatar_pos'][1])
            assert 1 < gain < 4 and finish['viewport_dir'][1] < -.19, (gain, finish)
            if case == 'far':
                request('Aerial', 'Crane', blocked=True)
            else:
                request('Aerial', 'Aerial')
        request('Follow', 'Follow')
        assert shader_counts(app) == before
    finally:
        save(out/'samples.json', samples)
    report = dict(coverage=case, samples=len(samples), shaders=before,
                  last_probe_s={s['request']: s['elapsed_s'] for s in samples if 'request' in s})
    save(out/'report.json', report)
    print('PASS', report, flush=True)


def exercise(app, args, out):
    ui = NativeUI(app)
    app.setting('AudioMaster', 0)
    resize(ui, 1504, 880)
    fit = app.out / 'power.fit'
    write_sim_fit(fit, watts=232)
    app.setting('SimulationFitPath', str(fit))
    app.setting('SimulationUseRoute', False)
    app.setting('SimulationEnabled', True)
    if args.streaming:
        app.call('ride.load_fit', path=str(args.route))
    else:
        ui.click('QuickRide')
    wait_for(lambda: app.call('perf.state'), lambda s: s.get('active') and s.get('prep_done'),
             args.prepare_timeout, 'ride ready')
    if args.streaming:
        time.sleep(2.5)
    app.call('sim.play')
    app.call('ride.start')
    start_at = 1.48 if args.streaming else 2.2
    wait_for(lambda: app.call('sim.info'), lambda s: s['position_sec'] >= start_at,
             description='simulation started')
    app.call('sim.pause')
    wait_for(lambda: app.call('sim.info'), lambda s: s['paused'], description='paused')
    before = shader_counts(app)
    samples = []

    def snap(name, *, panel=False):
        if panel:
            page()
        app.call('app.screenshot', path=str(out / (name + '.png')), inline=False)
        if panel:
            ui.click('SceneQualityClose')

    def state():
        sample = app.call('camera.sample')
        assert abs(math.dist(sample['viewport_dir'], [0, 0, 0])-1) < .001
        warmup = sample.pop('warmup')
        assert not warmup['error']
        samples.append({**{k: sample[k] for k in (
            'sim_time_sec', 'viewport_pos', 'viewport_dir', 'avatar_pos',
            'camera_shot_age', 'camera_shot_serial', 'cinematic_mode', 'cinematic_pending',
            'detail_id', 'detail_kind', 'detail_waiting', 'detail_on_lead', 'shot_aim',
            'detail_position', 'detail_facing', 'detail_body', 'detail_watching_group',
            'detail_active', 'detail_window_sec')},
            'invalidations': warmup['scene_invalidations'], 'follow_ready': warmup['follow_ready']})
        if args.streaming:
            samples[-1].update({k: warmup[k] for k in (
                'world_ready', 'follow_world_ready', 'world_pending',
                'actors_ready', 'resources_ready', 'delegated_tiles')})
        return sample

    def wait_mode(name, age=0, timeout=5):
        index = SHOTS[name]
        return wait_for(state, lambda s: s['cinematic_mode'] == index and s['camera_shot_age'] >= age,
                        seconds=timeout, description=name + ' at ' + str(age))

    def visible(button):
        return any(q['name'] == button for q in ui.controls())

    def page():
        if not visible('CameraShots'):
            ui.click('SceneQuality')
        if not visible('ShotFollow'):
            ui.click('CameraShots')
        controls = ui.controls()
        names = {c['name'] for c in controls}
        assert all('Shot'+k in names for k in SHOTS), names
        return controls

    def choose(name):
        page()
        ui.click('Shot'+name)
        if visible('SceneQualityClose'):
            ui.click('SceneQualityClose')

    def visit(name, age=0, timeout=5):
        choose(name)
        s = wait_mode(name, age, timeout)
        print(name, round(s['sim_time_sec'], 3), round(s['camera_shot_age'], 3),
              s['detail_kind'], s['detail_id'], flush=True)
        snap(name if not (out / (name + '.png')).exists() else name+'-again')
        return s

    def still():
        return app.call('sim.info')['position_sec']

    if args.streaming:
        return exercise_streaming(app, args.streaming, out, choose, state, snap, samples)

    locked_time = still()
    controls = page()
    save(out/'controls.json', controls)
    snap('angles')
    # No nearby dog at the start. A request can be cancelled by the same tile.
    ui.click('ShotDog')
    if state()['detail_waiting'] == 2:
        assert visible('ShotDog')
        snap('waiting')
        ui.click('ShotDog')
        assert state()['detail_waiting'] == 0
    # Cover both orientations, including the compact header on short screens.
    sizes, layouts = [], {}
    playback = ['SimRestart', 'SimBack', 'SimPause', 'SimStep', 'SimSlower',
                'SimFaster', 'SimRate', 'SimTime', 'SimSeek']
    for width, height in ((1440, 810), (1000, 600), (852, 483), (760, 440), (576, 902),
                          (512, 843), (350, 701), (960, 544), (640, 400)):
        resize(ui, width, height)
        rects = {c['name']: c['rect'] for c in page()}
        top = rects['CameraAutoCuts'][1]
        bottom = rects['SimPause'][1]+rects['SimPause'][3]+5
        for button in SHOTS:
            x, y, w, h = rects['Shot'+button]
            assert x >= 0 and x+w <= width and y+h <= top and y >= bottom, (width, button, rects)
            assert h >= 44, (button, h)
        keys = ['CameraAutoCuts', 'CameraShots', 'SceneQualityClose'] + ['Shot'+k for k in SHOTS]
        keys.extend(playback)
        layouts[str(width)+'x'+str(height)] = {k: rects[k] for k in keys}
        for i, key in enumerate(keys):
            x, y, w, h = rects[key]
            lower = 0 if key in playback else bottom
            assert x >= 0 and y >= lower and x+w <= width and y+h <= height, (width, key, rects[key])
            if key in playback[:6]:
                assert min(w, h) >= 32, (width, key, rects[key])
            if key == 'SimSeek':
                assert abs(w - (min(600, width-24)-20)) < 1, (width, rects[key])
            for other in keys[:i]:
                a, b, u, v = rects[other]
                assert x+w <= a+.01 or a+u <= x+.01 or y+h <= b+.01 or b+v <= y+.01, (
                    width, key, other, rects[key], rects[other])
        snap('panel-'+str(width))
        sizes.append([width, height])
        if width == 350:
            # At 350 px the old fixed 600 px panel left only six pixels of
            # Fast Forward visible. Check real Windows clicks while paused.
            start_speed = app.call('sim.info')['speed_x']
            ui.click('SimFaster')
            assert app.call('sim.info')['speed_x'] > start_speed
            ui.click('SimSlower')
            assert app.call('sim.info')['speed_x'] == start_speed
            app.call('sim.speed', mul=1/60)
            try:
                wait_for(lambda: app.call('sim.info'), lambda s: s['frame_mode'])
                labels = {c['name']: c['rect'] for c in ui.controls()}
                rate, stamp = labels['SimRate'], labels['SimTime']
                assert rate[0]+rate[2]+2 <= stamp[0], (rate, stamp)
                snap('panel-frame-mode')
            finally:
                app.call('sim.speed', mul=start_speed)
            assert abs(still()-locked_time) <= .01
        if width == 640:
            ui.click('ShotWheel')
            wait_mode('Wheel')
            assert abs(still()-locked_time) <= .01
    save(out/'layouts.json', layouts)
    # After the camera panel closes, cross both replay layout boundaries,
    # including a narrow portrait window and a return to the wide layout.
    bar = {}
    for w, h in ((320, 568), (571, 600), (572, 600), (623, 600), (624, 600)):
        resize(ui, w, h)
        rects = {c['name']: c['rect'] for c in ui.controls()}
        for key in playback:
            x, y, dw, dh = rects[key]
            assert min(x, y) >= 0 and x+dw <= w and y+dh <= h, (w, key, rects[key])
        x, y, dw, dh = rects['SimTime']
        fast = rects['SimFaster']
        if w < 572:
            assert y+dh < fast[1], (w, fast, rects['SimTime'])
        else:
            assert x > fast[0]+fast[2], (w, fast, rects['SimTime'])
        assert abs(rects['SimSeek'][2]-(min(600, w-24)-20)) < 1
        bar[str(w)+'x'+str(h)] = {k: rects[k] for k in playback}
        snap('replay-'+str(w))
    save(out/'replay.json', bar)
    resize(ui, 1504, 880)
    visit('Follow')
    for name in ('Crane', 'RideBy', 'Portrait'):
        ui.key(ord('V'))
        wait_mode(name)
        snap('paused-'+name)
        if name == 'Crane':
            snap('rising-active', panel=True)
            assert state()['cinematic_mode'] == SHOTS['Crane']
        assert abs(still()-locked_time) <= .01
    visit('Front')
    visit('Aerial')
    visit('Wheel')
    visit('RideBy')
    visit('Portrait')
    visit('Follow')
    fan = visit('Spectator')
    assert fan['detail_kind'] == 1 and int(fan['detail_id']) > 0
    assert fan['detail_window_sec'] >= 1.15
    assert fan['detail_active'] and fan['detail_watching_group']
    assert abs(still()-locked_time) <= .01
    app.call('sim.play')
    follow = wait_mode('Follow', timeout=9)
    fan_time = follow['sim_time_sec']-fan['sim_time_sec']
    assert 0.95 <= fan_time <= 3.9, ('missed passing window', fan_time)
    fans = [s for s in samples if s['cinematic_mode'] == SHOTS['Spectator']]
    assert fans
    for s in fans:
        assert s['detail_id'] == fan['detail_id'] and s['detail_active'] and s['detail_watching_group']
        subject, rider = s['detail_position'], s['avatar_pos']
        assert math.dist(subject, rider) <= 13.1
        for observer, direction, threshold in ((rider, 'detail_body', .07),
                                               (rider, 'detail_facing', .50),
                                               (s['viewport_pos'], 'detail_facing', .30)):
            dx, dz = (observer[i]-subject[i] for i in (0, 2))
            look = s[direction]
            assert dx*look[0] + dz*look[2] >= math.hypot(dx, dz)*threshold, (s, direction)
    # Start on a section with trees along the edge of the road.
    wait_for(still, lambda t: t >= 8.0, description='approach the trees')
    start = visit('Crane')
    for age in (2.5, 5, 7, 9):
        finish = wait_mode('Crane', age)
        snap('rise-'+str(age))
    delta = (finish['viewport_pos'][1]-finish['avatar_pos'][1] -
             start['viewport_pos'][1]+start['avatar_pos'][1])
    separation = math.dist(finish['viewport_pos'], finish['avatar_pos'])
    tilt = start['viewport_dir'][1] - finish['viewport_dir'][1]
    assert 1.0 < delta < 4.0, ('expected low rise', delta)
    assert 4.0 < separation < 8.5 and tilt > .16, ('lost trailing view', separation, tilt)
    choose('Dog')
    dog = wait_mode('Dog', .4, timeout=32)
    assert dog['detail_kind'] == 2 and int(dog['detail_id']) > 0
    snap('Dog')
    assert wait_mode('Dog', 2.4)['detail_id'] == dog['detail_id']
    follow = wait_mode('Follow', timeout=8)
    dog_time = follow['sim_time_sec'] - dog['sim_time_sec'] + dog['camera_shot_age']
    assert 3.5 <= dog_time <= 5.4, dog_time
    for name in ('Portrait', 'Wheel', 'RideBy'):
        s = visit(name, .65)
        assert s['detail_kind'] == 0
        wait_mode(name, 2.6)
        snap(name+'-later')
    # Manual hold keeps the same tracking shot after its normal timer.
    # Return to automatic without disturbing the current camera owner.
    page()
    ui.click('CameraAutoCuts')
    assert not state()['auto_cuts']
    snap('manual')
    visit('Portrait')
    held = wait_mode('Portrait', 5.2, timeout=9)
    assert not held['auto_cuts']
    page()
    ui.click('CameraAutoCuts')
    assert state()['auto_cuts']
    visit('Follow')
    after = shader_counts(app)
    assert before == after, (before, after)
    # A direct choice replaces free view on the same paused FIT frame.
    app.call('sim.pause')
    wait_for(lambda: app.call('sim.info'), lambda s: s['paused'], description='second pause')
    still_frame = still()
    for ring_mode in ('thirdperson', 'free'):
        ui.key(ord('C'))
        wait_for(state, lambda s: s['ring_mode'] == ring_mode, seconds=4, description=ring_mode)
    direct = visit('Portrait', timeout=8)
    assert direct['ring_mode'] == 'cinematic' and not direct['camera_replaying']
    assert abs(still()-still_frame) <= .01
    # Disabled people also hide the bike, so only landscape views are available.
    app.call('perf.set', riders=False, persist=False)
    wait_mode('Follow', timeout=9)
    enabled = {c['name']: c.get('enabled', True) for c in page()}
    snap('disabled')
    assert all(not enabled['Shot'+k] for k in ('Dog', 'Spectator', 'Wheel', 'RideBy', 'Portrait')), enabled
    assert all(enabled['Shot'+k] for k in ('Crane', 'Follow', 'Aerial', 'Front')), enabled
    ui.click('SceneQualityClose')
    for name in ('Crane', 'Front'):
        ui.key(ord('V'))
        wait_mode(name, timeout=7)
    assert state()['detail_waiting'] == 0
    app.call('perf.set', riders=True, persist=False)
    visit('Wheel', timeout=8)
    assert abs(still()-still_frame) <= .01
    report = dict(style=args.style, paused=True, shots=SHOTS, samples=len(samples),
                  free_to_portrait=True, hidden_people_skipped=True, panel_sizes=sizes,
                  language=args.language,
                  manual_portrait_seconds=held['camera_shot_age'],
                  spectator_seconds=fan_time, dog_seconds=dog_time, crane_rise_m=delta,
                  spectator_max_m=max(math.dist(s['detail_position'], s['avatar_pos']) for s in fans),
                  crane_rider_distance_m=separation, crane_tilt_delta=tilt,
                  scene_invalidations=samples[-1]['invalidations']-samples[0]['invalidations'],
                  shaders_before=before, shaders_after=after)
    save(out/'samples.json', samples)
    save(out/'report.json', report)
    print('PASS', report, flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--game', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--out', type=Path)
    parser.add_argument('--prepare-timeout', type=int, default=420)
    parser.add_argument('--language', choices=('ru', 'en'), default='ru')
    parser.add_argument('--style', choices=('natural', 'anime', 'fantasy'), default='natural')
    parser.add_argument('--msaa', type=int, default=4)
    parser.add_argument('--streaming', choices=('near', 'far', 'full'),
                        help='Streaming test with missing nearby tiles, missing distant tiles or all tiles')
    parser.add_argument('--route', type=Path, help='Route starting near the test tile boundary')
    parser.add_argument('--cache', type=Path, help='Isolated offline test cache for this case')
    args = parser.parse_args()
    if args.streaming:
        if not (args.route and args.route.is_file() and args.cache and (args.cache/'o3dt').is_dir()):
            parser.error('--streaming requires --route and --cache with an o3dt folder')
        args.route = args.route.resolve()
        args.cache = args.cache.resolve()
    elif args.route or args.cache:
        parser.error('Use --streaming with --route and --cache')
    out = (args.out or Path(tempfile.mkdtemp(prefix='rezvivo-shots-'))).resolve()
    app = GameSession(args.game.resolve(), out/'profile', graphics=dict(msaa=args.msaa, fps_limit=30))
    app.env.update(REZVIVO_TEST_HIDDEN='1', REZVIVO_OFFLINE='1', REZVIVO_TEST_BOT_SEED='3')
    if args.streaming:
        app.env.update(REZVIVO_TEST_CACHE_ROOT=str(args.cache),
                       REZVIVO_TILE_KNOWLEDGE_ROOT=str(out/'probe-data'))
    elif not app.env.get('REZVIVO_TEST_CACHE_ROOT'):
        app.env['REZVIVO_TEST_CACHE_ROOT'] = str(out/'cache')
    file = app.out / 'settings.json'
    conf = json.loads(file.read_text(encoding='utf-8-sig'))
    conf['ui'].update(language=args.language, ride_day_phase=0, ride_style=args.style)
    save(file, conf)
    save(app.out/'accounts/0/experience.json', dict(rider=dict(nickname='Rider', weight=74, ftp=235)))
    with GPULock(), app:
        exercise(app, args, out)


if __name__ == '__main__':
    main()
