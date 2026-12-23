"""Check the game-rendered anime face, blink and smile on a paused pose.

Pillow is used only to sample the RGB buffers in the captured frames.
The timing of each shot depends on rendered frames, not a sleep in seconds.
"""
import argparse
import json
import math
from pathlib import Path
import tempfile

from PIL import Image, ImageChops, ImageStat

from AnimeStyleMcpTest import save, shader_counts
from McpHarness import GameSession, GPULock, write_sim_fit
from MenuFlowMcpTest import resize
from RideRecoveryFocusMcpTest import NativeUI, wait_for


def camera(app, target, delta):
    norm = sum(v*v for v in delta) ** .5
    app.call('camera.set_mode', mode='free')
    app.call('camera.set_view', **dict(zip(('x', 'y', 'z', 'dx', 'dy', 'dz'),
             [a+b for a, b in zip(target, delta)] + [-v/norm for v in delta])))


def capture(app, path):
    frames = app.call('perf.state')['screen_frames']
    wait_for(lambda: app.call('perf.state'), lambda s: s['screen_frames'] >= frames+3,
             description='presented frames')
    app.call('app.screenshot', path=str(path), inline=False)
    with Image.open(path) as im:
        rgb = im.convert('RGB')
    # A rejected object shader is visible as CGE's magenta default material.
    # This can leave the frame rate, face state and warm-up counters intact.
    r, g, b = rgb.split()
    hot = [0]*245+[255]*11
    mask = ImageChops.darker(r.point(hot), b.point(hot))
    pixels = ImageChops.darker(mask, g.point([255]*16+[0]*240)).histogram()[255]
    assert pixels < 64, (path.name, 'magenta fallback pixels', pixels)
    return rgb


def mae(a, b, rect):
    """Mean absolute error in 8-bit RGB levels over one facial feature."""
    return sum(ImageStat.Stat(ImageChops.difference(a, b).crop(rect)).mean) / 3


def cheek_shading(image):
    """Fixed backlit portrait. Look for an extra border *inside* the cheek.
    Skip the silhouette, hair, ink and mouth. The old face mask dropped
    39 green levels in 8 px across nearly the entire lower cheek.
    """
    skin = image.load()
    jumps = []
    for y in range(606, 646, 2):
        run = []
        for x in range(622, 701):
            r, g, b = skin[x, y]
            if not (r > g+22 and g > b+15 and g >= 93):
                break
            run.append(g)
        # Discard antialiasing and the thin shaded rim at the silhouette.
        if len(run) >= 20:
            jumps.append(max(abs(run[i]-run[i-8]) for i in range(8, len(run)-5)))
    def median(box):
        return ImageStat.Stat(image.crop(box)).median[1]
    result = dict(valid_rows=len(jumps), contour_rows=sum(jump >= 27 for jump in jumps),
                  cheek=median((604, 602, 621, 620)), neck=median((558, 717, 589, 738)))
    return result


def opening(image):
    """Count rows spanning the cool iris of each eye in the fixed frontal shot.

    Changing the material alone passes the round-trip colour check but leaves
    the pose cache with the small aperture of the first frame.
    """
    def coloured(x, y):
        r, g, b = image.getpixel((x, y))
        return r < 128 and b > r

    return [sum(sum(coloured(x, y) for x in range(left, right)) >= 6
                for y in range(475, 527)) for left, right in ((515,575), (637,698))]


def exercise(app, args, out):
    ui = NativeUI(app)
    app.setting('AudioMaster', 0)
    resize(ui, 1184, 884)
    power = app.out / 'power.fit'
    write_sim_fit(power, watts=232)
    app.setting('SimulationFitPath', str(power))
    app.setting('SimulationUseRoute', False)
    app.setting('SimulationEnabled', True)
    ui.click('QuickRide')
    wait_for(lambda: app.call('perf.state'), lambda s: s.get('active') and s.get('prep_done'),
             args.prepare_timeout, 'island ride')
    app.call('sim.play')
    app.call('ride.start')
    wait_for(lambda: app.call('sim.info'), lambda s: s['position_sec'] >= 2.8,
             description='rider simulation')
    app.call('sim.pause')
    wait_for(lambda: app.call('sim.info'), lambda s: s['paused'], description='paused pose')
    initial = shader_counts(app)
    anchor = app.call('camera.sample')['avatar_pos']

    def expression(t=0, smile=0, jaw=.02, strain=.04, manual=True, effort=.56, load=.71):
        return app.call('bike.motion_sample', phase=.29, cadence=80, breath=.21,
                        breath_load=load, effort=effort, pose_index=0, time=10, face_time=t,
                        manual_face=manual, jaw=jaw, smile=smile, strain=strain,
                        look_yaw=0, look_pitch=0, deterministic=True, anchor=anchor,
                        facing=[0, 0, -1])

    def set_style(enabled):
        app.call('fx.configure', anime=enabled)
        wait_for(lambda: app.call('fx.configure'),
                 lambda s: s['anime_active'] == enabled and s['anime_portraits'] == enabled,
                 description='screen and face modes agree')

    head = expression()['sample']['joints']['Head']
    target = [a+b for a, b in zip(anchor, (head[2], head[1]+.049, -head[0]-.067))]
    camera(app, target, [.01, -.11, -.62])
    expression()
    set_style(False)
    plain = capture(app, out/'natural.png')
    set_style(True)
    anime = capture(app, out/'anime.png')
    set_style(False)
    restored = capture(app, out/'natural-again.png')
    set_style(True)
    again = capture(app, out/'anime-again.png')
    closed = expression(t=1.85)
    assert closed['sample_face']['blink'] > .96
    blink = capture(app, out/'blink.png')
    happy = expression(smile=1, jaw=.44, strain=0)
    assert happy['sample_face']['smile'] > .95 and happy['sample_face']['blink'] < .05
    smile = capture(app, out/'smile.png')
    loads = {}
    for key, effort, load in [('start',0,0), ('ftp',1,1), ('sprint',1.5,1.4), ('recovery',0,0)]:
        state = expression(t=0, manual=False, effort=effort, load=load)['sample_face']
        loads[key] = {k: state[k] for k in ('jaw','smile','strain')}
        capture(app, out/f'auto-{key}.png')
    assert loads['start']['smile'] > .55 and loads['start']['strain'] == 0, loads
    assert loads['start']['smile'] > loads['ftp']['smile'] > loads['sprint']['smile'] > .28, loads
    assert loads['sprint']['strain'] > loads['ftp']['strain'] > .07, loads
    assert loads['sprint']['jaw'] > loads['ftp']['jaw'] > loads['start']['jaw'], loads
    assert loads['recovery'] == loads['start'], loads
    camera(app, target, [-.24, -.085, -.37])
    expression()
    capture(app, out/'three-quarters.png')
    camera(app, target, [.49, .004, -.15])
    expression(strain=.94, jaw=.62)
    capture(app, out/'profile.png')
    face = (511, 440, 700, 624)
    errors = dict(style=mae(plain, anime, face), restored=mae(plain, restored, face),
                  restored_anime=mae(anime, again, face),
                  blink=mae(anime, blink, (510, 477, 700, 520)),
                  smile=mae(anime, smile, (555, 583, 650, 645)))
    spectators = app.call('bots.people')['spectators']['people']
    women = [z for z in spectators if z['visible'] and z['sex']>.5 and max(z['seat'],z['squat'])<.1]
    assert women, 'expected a standing spectator at this location and seed'
    z = women[0]
    angle = z['body_yaw']+.7*z['look_yaw']
    crowd = {}
    for tag, height, distance, pitch, box in [
            ('head',1.515,.79,.045,(406,235,778,658)),
            ('uniform',.868,2.77,.22,(445,270,736,656))]:
        target = z['x'], z['y']+height, z['z']
        camera(app, target, [distance*math.sin(angle), pitch, distance*math.cos(angle)])
        first = capture(app, out/f'fan-{tag}.png')
        set_style(False)
        natural = capture(app, out/f'fan-{tag}-natural.png')
        set_style(True)
        second = capture(app, out/f'fan-{tag}-restored.png')
        crowd[tag] = dict(style=mae(first, natural, box), restore=mae(first, second, box))
        assert crowd[tag]['style'] > 11 and crowd[tag]['restore'] < 3, crowd
        if tag == 'head':
            light = cheek_shading(first)
            crowd[tag]['shading'] = light
            assert light['valid_rows'] >= 10, light
            assert light['contour_rows'] < .4*light['valid_rows'], light
            assert abs(light['cheek']-light['neck']) < 33, light
    after = shader_counts(app)
    eyes = dict(natural=opening(plain), anime=opening(anime), closed=opening(blink))
    save(out/'result.json', dict(counts=initial, after=after, rgb_mae=errors, eye_rows=eyes, automatic=loads, spectator=crowd))
    assert min(eyes['anime']) > max(eyes['natural']) + 7, eyes
    assert min(eyes['anime']) > max(eyes['closed']) + 8, eyes
    assert initial == after, (initial, after)
    assert errors['style'] > 12 and max(errors['restored'], errors['restored_anime']) < 2, errors
    assert errors['blink'] > 10 and errors['smile'] > 4, errors
    print('PASS sealed shaders, material and geometry restore, expression changes', errors, eyes)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--game', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--out', type=Path)
    parser.add_argument('--msaa', type=int, default=4)
    parser.add_argument('--start', choices=('natural', 'anime'), default='natural')
    parser.add_argument('--prepare-timeout', type=int, default=420)
    args = parser.parse_args()
    out = (args.out or Path(tempfile.mkdtemp(prefix='rezvivo-portrait-'))).resolve()
    app = GameSession(args.game.resolve(), out/'profile',
                      graphics=dict(msaa=args.msaa, fps_limit=30, cinematic_softening=0))
    app.env.update(REZVIVO_TEST_HIDDEN='1', REZVIVO_OFFLINE='1', REZVIVO_TEST_BOT_SEED='3')
    if not app.env.get('REZVIVO_TEST_CACHE_ROOT'):
        app.env['REZVIVO_TEST_CACHE_ROOT'] = str(out/'cache')
    file = app.out / 'settings.json'
    conf = json.loads(file.read_text(encoding='utf-8-sig'))
    conf['ui'].update(language='ru', ride_day_phase=0, ride_style=args.start)
    save(file, conf)
    save(app.out/'accounts/0/experience.json', dict(rider=dict(nickname='Rider', weight=74, ftp=235)))
    with GPULock(), app:
        exercise(app, args, out)


if __name__ == '__main__':
    main()
