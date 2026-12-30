package grove.blocks;

import org.teavm.jso.JSBody;
import org.teavm.jso.JSFunctor;
import org.teavm.jso.JSObject;
import org.teavm.jso.browser.Window;
import org.teavm.jso.canvas.CanvasRenderingContext2D;
import org.teavm.jso.canvas.ImageData;
import org.teavm.jso.dom.html.HTMLCanvasElement;
import org.teavm.jso.typedarrays.Uint8ClampedArray;

/** Browser entry for the Java Grove Blocks game. TeaVM compiles this with the shared game sources. */
public final class WebGrove {
    private static GameCore game;
    private static SoftCanvas hud;
    private static HTMLCanvasElement canvas;
    private static CanvasRenderingContext2D ctx;
    private static ImageData image;
    private static long lastMs;
    private static boolean locked;
    private static int lastMouseX;
    private static int lastMouseY;
    private static boolean haveMouse;

    private WebGrove() {}

    public static void main(String[] args) {
        canvas = (HTMLCanvasElement) Window.current().getDocument().getElementById("grove");
        ctx = (CanvasRenderingContext2D) canvas.getContext("2d");
        game = new GameCore() {
            @Override
            void persistSave(String text) {
                saveLocal(text);
            }
        };
        game.bootWorld();
        String saved = loadLocal();
        if (saved != null) game.loadSaveText(saved);
        hud = new SoftCanvas();
        bindInput();
        lastMs = (long) now();
        frame(WebGrove::tick);
        setStatus("ready");
    }

    private static void tick() {
        long now = (long) now();
        double dt = (now - lastMs) / 1000.0;
        lastMs = now;
        resize();
        if (game.playing) game.update(dt);
        game.renderer.resize(game.viewW, game.viewH);
        World.Hit aim = game.playing && game.screen == null ? game.aimed() : null;
        game.renderer.render(game.player, game.world, aim);
        hud.begin(game.renderer.pixels, game.viewW, game.viewH);
        game.gui.chooseScale(game.viewW, game.viewH);
        game.gui.hits.clear();
        game.gui.drawHud(hud, game, game.viewW, game.viewH);
        present();
        frame(WebGrove::tick);
    }

    private static void resize() {
        int w = Math.max(2, canvas.getClientWidth());
        int h = Math.max(2, canvas.getClientHeight());
        if (canvas.getWidth() != w || canvas.getHeight() != h) {
            canvas.setWidth(w);
            canvas.setHeight(h);
            image = null;
        }
        game.viewW = canvas.getWidth();
        game.viewH = canvas.getHeight();
    }

    private static void present() {
        if (image == null || image.getWidth() != hud.width || image.getHeight() != hud.height) {
            image = ctx.createImageData(hud.width, hud.height);
        }
        Uint8ClampedArray data = image.getData();
        int[] px = hud.pixels;
        for (int i = 0, p = 0; i < px.length; i++) {
            int c = px[i];
            data.set(p++, (c >> 16) & 255);
            data.set(p++, (c >> 8) & 255);
            data.set(p++, c & 255);
            data.set(p++, 255);
        }
        ctx.putImageData(image, 0, 0);
    }

    private static void bindInput() {
        canvas.addEventListener("mousedown", evt -> {
            canvas.focus();
            int button = mouseButton(evt);
            game.pointerDown(mouseX(evt), mouseY(evt), button, shiftKey(evt));
            if (game.playing && game.screen == null) requestLock();
            evt.preventDefault();
        });
        Window.current().getDocument().addEventListener("mouseup", evt -> {
            game.pointerUp(mouseButton(evt));
        });
        canvas.addEventListener("mousemove", evt -> {
            int x = mouseX(evt);
            int y = mouseY(evt);
            game.pointerMove(x, y);
            if (game.captured && game.screen == null) {
                if (locked) {
                    game.lookDelta(movementX(evt), movementY(evt));
                } else if (haveMouse) {
                    game.lookDelta(x - lastMouseX, y - lastMouseY);
                }
            }
            lastMouseX = x;
            lastMouseY = y;
            haveMouse = true;
        });
        canvas.addEventListener("wheel", evt -> {
            game.wheel(wheelDelta(evt));
            evt.preventDefault();
        });
        canvas.addEventListener("contextmenu", evt -> evt.preventDefault());
        Window.current().getDocument().addEventListener("keydown", evt -> {
            int code = keyCode(evt);
            game.keyDown(code);
            if (code == GameCore.VK_ESCAPE) exitLock();
            if (game.screen != null) exitLock();
            evt.preventDefault();
        });
        Window.current().getDocument().addEventListener("keyup", evt -> {
            game.keyUp(keyCode(evt));
        });
        Window.current().getDocument().addEventListener("pointerlockchange", evt -> {
            locked = pointerLocked();
        });
        canvas.setAttribute("tabindex", "0");
    }

    @JSFunctor
    interface FrameCallback extends JSObject {
        void onFrame();
    }

    @JSBody(params = "callback", script = "requestAnimationFrame(function() { callback(); });")
    private static native void frame(FrameCallback callback);

    @JSBody(script = "return Date.now();")
    private static native double now();

    @JSBody(params = "text", script = "try { localStorage.setItem('grove-blocks-java', text); } catch (e) {}")
    private static native void saveLocal(String text);

    @JSBody(script = "try { return localStorage.getItem('grove-blocks-java'); } catch (e) { return null; }")
    private static native String loadLocal();

    @JSBody(params = "text", script = "window.groveStatus = text;")
    private static native void setStatus(String text);

    @JSBody(script = "var c = document.getElementById('grove'); if (!c || !c.requestPointerLock) return; try { var pending = c.requestPointerLock(); if (pending && pending.catch) pending.catch(function() {}); } catch (e) {}")
    private static native void requestLock();

    @JSBody(script = "if (document.exitPointerLock) document.exitPointerLock();")
    private static native void exitLock();

    @JSBody(script = "return document.pointerLockElement === document.getElementById('grove');")
    private static native boolean pointerLocked();

    @JSBody(params = "evt", script = "var r = document.getElementById('grove').getBoundingClientRect(); return Math.round((evt.clientX - r.left) * document.getElementById('grove').width / r.width);")
    private static native int mouseX(JSObject evt);

    @JSBody(params = "evt", script = "var r = document.getElementById('grove').getBoundingClientRect(); return Math.round((evt.clientY - r.top) * document.getElementById('grove').height / r.height);")
    private static native int mouseY(JSObject evt);

    @JSBody(params = "evt", script = "return evt.button === 2 ? 3 : 1;")
    private static native int mouseButton(JSObject evt);

    @JSBody(params = "evt", script = "return !!evt.shiftKey;")
    private static native boolean shiftKey(JSObject evt);

    @JSBody(params = "evt", script = "return evt.movementX || 0;")
    private static native int movementX(JSObject evt);

    @JSBody(params = "evt", script = "return evt.movementY || 0;")
    private static native int movementY(JSObject evt);

    @JSBody(params = "evt", script = "return evt.deltaY > 0 ? 1 : evt.deltaY < 0 ? -1 : 0;")
    private static native int wheelDelta(JSObject evt);

    @JSBody(params = "evt", script = "return evt.keyCode || evt.which || 0;")
    private static native int keyCode(JSObject evt);
}
