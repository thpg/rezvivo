'''Exercise ride styles through the native menu and the in-ride panel.

Uses a disposable offline profile, the packaged island, and native input.
Optional paired captures keep the camera, simulation and GPU settings fixed.
Pass --krylatskoye PATH_TO_TEST_CACHE to time the packaged GPX with a
separate populated copy of the OSM cache. The test stays offline.
'''
import argparse
import json
from pathlib import Path
import tempfile
import time

from McpHarness import GameSession, GPULock
from MenuFlowMcpTest import resize
from RideRecoveryFocusMcpTest import NativeUI, assert_layout, wait_for


def save(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding='utf-8')


def shader_counts(app):
    info = app.call('camera.sample')['warmup']['shader_library']
    assert info['sealed'] and info['runtime_violations'] == 0, info
    return {k: info[k] for k in ('compiles', 'links', 'binary_loads', 'pipeline_creations')}


def benchmark(app, out, seconds, repetitions, *, real=False):
    app.call('app.fps_mode', mode='max')
    app.call('ride.stop')
    app.call('perf.set', anim=False)
    records = []
    for view, chase in (('road', [4.1, 1.53, -.71, 1.03]),
                        ('horizon', [-3.61, 1.13, 1.63, 1.01]),
                        ('overhead', [16, 23, 18, 12]),
                        ('portrait', [-.96, 1.4, .29, 1.48])):
        app.call('camera.chase', distance=chase[0], height=chase[1],
                 side=chase[2], aim_height=chase[3], active=True)
        time.sleep(2)
        c = app.call('camera.sample')
        app.call('camera.set_mode', mode='free')
        app.call('camera.set_view', **dict(zip(('x','y','z','dx','dy','dz'),
                 c['viewport_pos'] + c['viewport_dir'])))
        time.sleep(1.5)
        locked = app.call('camera.sample')
        geometry = None
        if real:
            wait_for(lambda: app.call('perf.state', geometry=True),
                     lambda s: s.get('osm_active_tiles', 0) > 0 and not s.get('osm_pending_tiles'),
                     90, 'OSM tile preparation')
        for i in range(repetitions):
            for painted in ((False, True) if i % 2 == 0 else (True, False)):
                fx = app.call('fx.configure', anime=painted)
                assert fx['anime_active'] == painted and not fx['trip']
                time.sleep(1.0)
                snap = app.call('camera.sample')
                for component in ('viewport_pos', 'viewport_dir'):
                    assert all(abs(x-y) < 1e-4 for x, y in zip(locked[component], snap[component])), (view,component)
                app.call('perf.capture', action='start')
                time.sleep(seconds)
                capture = app.call('perf.capture', action='stop')
                assert capture['frame']['samples'] >= 5
                # Read diagnostics after the timed interval. A fixed camera
                # can still see different geometry during tile streaming.
                info = app.call('perf.state', geometry=True)
                people = app.call('bots.people')
                assert info['screen_frames'] > 0 and info['draw_calls'] > 0, info
                if real:
                    current = (info['osm_active_tiles'], info['osm_active_triangles'])
                    assert min(current) > 0 and info['osm_pending_tiles'] == 0, current
                    if geometry is None:
                        geometry = current
                    assert current == geometry, (view, geometry, current)
                scene = {k: info[k] for k in (
                    'fps_mode', 'anim', 'shadows', 'world_shadows', 'riders',
                    'rider_render_visible', 'traffic_animation', 'terrain',
                    'draw_calls', 'shapes_visible', 'osm_pending_tiles',
                    'osm_active_tiles', 'osm_active_triangles', 'grass',
                    'buildings', 'ground', 'tree_season') if k in info}
                scene.update(rtx=info['rtx']['enabled'],
                             pedestrians=sum(1 for person in people.get('people', []) if person.get('visible')),
                             spectators=sum(1 for person in people.get('spectators', {}).get('people', [])
                                            if person.get('visible')))
                item = dict(view=view, style=fx['style'], run=i+1, scene=scene,
                            position=snap['viewport_pos'], direction=snap['viewport_dir'],
                            frame=capture['frame'], gpu=capture['gpu'],
                            resolution=[capture['width'], capture['height']])
                records.append(item)
                print(view, fx['style'], round(capture['frame']['fps'], 2),
                      'FPS, GPU', round(capture['gpu']['median_ms'], 2), 'ms', flush=True)
                save(out / 'timings.json', records)
                if i == 0:
                    app.call('app.screenshot', path=str(out / (view+'-'+fx['style']+'.png')), inline=False)
    app.call('fx.configure', anime=True)
    return records


def exercise(app, args, out):
    ui = NativeUI(app)
    app.setting('AudioMaster', 0)
    resize(ui, args.width, args.height)

    if args.krylatskoye:
        path = app.game/'data/ready-routes/krylatskoye-small-circuit.gpx'
        app.call('ride.load_fit', path=str(path))
        wait_for(lambda: app.call('perf.state'), lambda s: s.get('active') and s.get('prep_done'),
                 args.prepare_timeout, 'Krylatskoye ride')
        time.sleep(2.5)
        app.call('ride.start')
        assert app.call('fx.configure')['anime_active']
        counts = shader_counts(app)
        benchmark(app, out, args.seconds, args.repetitions, real=True)
        after = shader_counts(app)
        assert counts == after
        save(out/'result.json', dict(counts=counts, after=after))
        print('PASS Krylatskoye, stable geometry per camera and sealed shaders')
        return

    def shown(name):
        return next((c for c in ui.controls() if c['name'] == name), None)

    def style(expected):
        value = wait_for(lambda: app.call('fx.configure'),
                         lambda s: s['style'] == expected and
                         s['anime_portraits'] == (expected == 'anime'), description=expected)
        assert value['anime_active'] == (expected == 'anime')
        assert value['trip'] == (expected == 'fantasy')
        if expected == 'anime':
            assert not any(value[k] for k in ('trip_strength','trip_trail','trip_plants','trip_draws'))
        settings = json.loads((app.out/'settings.json').read_text(encoding='utf-8-sig'))['ui']
        assert settings['ride_style'] == expected and settings['ride_trip'] == value['trip']
        return value

    ui.click('Atmosphere')
    assert 'Фэнтези' in shown('SceneChoice3')['caption'], 'legacy style lost'
    ui.click('SceneChoice3')
    assert_layout(ui.controls(), ['SceneChoice30','SceneChoice31','SceneChoice32'], ui.size())
    assert shown('SceneChoice32')['caption'] == 'Аниме'
    ui.click('SceneChoice32')
    ui.click('DismissSheet')
    assert any('Аниме' in c.get('caption', '') for c in ui.controls())
    ui.click('QuickRide')
    wait_for(lambda: app.call('perf.state'), lambda s: s.get('active') and s.get('prep_done'),
             args.prepare_timeout, 'island ride')
    app.call('ride.start')
    initial = style('anime')
    counts = shader_counts(app)
    ui.click('SceneQuality')
    tools = ['FxSeason','FxTimeOfDay','FxTrip','FxAnime']
    elements = ['QualityGround','QualityBuildings','QualityTrees','QualityGrass','QualityRiders','QualityCars']
    assert_layout(ui.controls(), tools+elements, ui.size())
    app.call('app.screenshot', path=str(out / 'panel.png'), inline=False)
    ui.click('FxTrip')
    style('fantasy')
    wait_for(lambda: app.call('fx.configure'), lambda s: s['trip_strength'] > .18,
             description='fantasy fade-in')
    ui.click('FxAnime')
    style('anime')
    ui.click('FxAnime')
    natural = style('natural')
    assert initial['active_passes'] == natural['active_passes'] + 1
    ui.click('FxAnime')
    ui.click('SceneQualityClose')
    ui.key(ord('B'))
    bypass = wait_for(lambda: app.call('fx.configure'), lambda s: not s['anime_portraits'],
                      description='standard faces with master bypass')
    assert bypass['style'] == 'anime' and not bypass['anime_active'] and not bypass['enabled']
    ui.key(ord('B'))
    style('anime')
    if args.seconds:
        benchmark(app, out, args.seconds, args.repetitions)
    assert shader_counts(app) == counts, 'style switching changed sealed library'
    save(out/'result.json', dict(counts=counts, after=shader_counts(app), style=style('anime')))
    print('PASS legacy fallback, Start, Fantasy, Anime, Natural, bypass and sealed shaders', flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--game', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--out', type=Path)
    parser.add_argument('--msaa', type=int, default=0)
    parser.add_argument('--width', type=int, default=1440)
    parser.add_argument('--height', type=int, default=810)
    parser.add_argument('--prepare-timeout', type=int, default=420)
    parser.add_argument('--seconds', type=float, default=0)
    parser.add_argument('--repetitions', type=int, default=2)
    parser.add_argument('--krylatskoye', type=Path, metavar='TEST_CACHE',
                        help='Use a copy of the prepared OSM cache for the small circuit')
    args = parser.parse_args()
    if args.repetitions <= 0 or args.seconds < 0:
        parser.error('Provide positive repetitions and non-negative capture duration')
    graphics = dict(msaa=args.msaa, fps_limit=30)
    if args.krylatskoye:
        args.krylatskoye = args.krylatskoye.resolve()
        if not (args.krylatskoye/'o3dt').is_dir():
            parser.error('An offline test cache with an o3dt folder is required')
        args.seconds = args.seconds or 4
        graphics.update(cinematic_softening=0, world_shadow_backend=3,
                        vegetation_quality=2, vegetation_adaptive=0, vegetation_complexity=3)
    out = (args.out or Path(tempfile.mkdtemp(prefix='rezvivo-anime-'))).resolve()
    app = GameSession(args.game.resolve(), out/'profile', graphics=graphics,
                      cache_root=args.krylatskoye)
    app.env.update(REZVIVO_TEST_HIDDEN='1', REZVIVO_OFFLINE='1', REZVIVO_TEST_BOT_SEED='3')
    if not app.env.get('REZVIVO_TEST_CACHE_ROOT'):
        app.env['REZVIVO_TEST_CACHE_ROOT'] = str(out/'cache')
    file = app.out/'settings.json'
    config = json.loads(file.read_text(encoding='utf-8-sig'))
    config['ui'].update(language='ru', ride_trip=True, ride_day_phase=0)
    if args.krylatskoye:
        app.env['REZVIVO_TILE_KNOWLEDGE_ROOT'] = str(out/'probe-data')
        config['ui'].update(ride_trip=False, ride_style='anime')
        save(app.out/'accounts/0/experience.json', dict(rider=dict(nickname='Райдер', weight=74, ftp=235)))
    save(file, config)
    with GPULock(), app:
        exercise(app, args, out)
    print(out)


if __name__ == '__main__':
    main()
