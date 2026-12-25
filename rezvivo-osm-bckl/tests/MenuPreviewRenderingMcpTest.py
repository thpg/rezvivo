"""Check the real pixels behind the route toolbar and the first stock jersey tint."""
import argparse
from pathlib import Path
import tempfile
import time
from PIL import Image, ImageChops

from McpHarness import GPULock, GameSession
from MenuFlowMcpTest import resize
from RideRecoveryFocusMcpTest import NativeUI, wait_for


def check(app, game, out):
    ui = NativeUI(app)
    app.setting('AudioMaster', 0)
    resize(ui, 1600, 900)

    def shot(name):
        time.sleep(.25)
        path = out / (name + '.png')
        app.call('app.screenshot', path=str(path), inline=False)
        with Image.open(path) as im:
            return im.convert('RGB')

    def red_area(im):
        # Exclude the palette, buttons and header. Only the rendered preview counts.
        w, h = im.size
        r, g, b = im.crop((w*2//5, h//6, w*9//10, h*4//5)).split()
        red = ImageChops.subtract(r, ImageChops.lighter(g, b))
        return sum(red.histogram()[60:])

    app.call('app.open_file', path=str(game/'data/ready-routes/krylatskoye-small-circuit.gpx'))
    wait_for(ui.controls, lambda cs: any(c['name'] == 'WorldFollowTrack' for c in cs),
             30, 'real-route editor')
    im = shot('route')
    # The left outside margin beside the toolbar must retain the menu canvas.
    assert min(im.getpixel((4, im.height//5))) > 180, 'Missing route page background'
    ui.click('NavStart')
    ui.click('RiderAndBike')
    wait_for(lambda: app.call('bikefit.status'),
             lambda d: d.get('rider_loaded') and not d.get('preview_loading'),
             120, 'stock rider without saved dyes')
    app.call('bikefit.camera', yaw=29, zoom=1.05)
    app.call('bikefit.animation', paused=True, phase=.23)
    before = red_area(shot('stock'))
    app.call('bikefit.set_color', slot='jersey', r=235, g=33, b=35)
    first = red_area(shot('red'))
    app.call('bikefit.set_color', slot='jersey', r=38, g=82, b=184)
    second = red_area(shot('blue'))
    app.call('bikefit.set_color', slot='jersey', on=False)
    reset = red_area(shot('reset'))
    print('Jersey red pixels', before, first, second, reset)
    assert first > max(before, second, reset) + im.width * im.height * .003
    assert abs(reset - before) < im.width * im.height * .001
    print('PASS route canvas and stock rider first live tint, change, reset')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--game', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--exe', default='third_person_navigation.exe')
    parser.add_argument('--out', type=Path)
    args = parser.parse_args()
    root = args.game.resolve()
    out = Path(tempfile.mkdtemp(prefix='menu-preview-', dir=args.out)).resolve()
    session = GameSession(root, out, dict(fps_limit=30, msaa=4),
                          cache_root=out/'cache', executable=args.exe)
    session.env.update(REZVIVO_TEST_HIDDEN='1', REZVIVO_OFFLINE='1', ALSOFT_DRIVERS='null')
    with GPULock(), session as app:
        check(app, root, out)
