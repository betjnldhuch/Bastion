package com.gta.game;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;
import java.util.LinkedHashMap;
import java.util.Map;

/** The engine owns map gestures and waypoints. Only the tab strip takes touches on the map. */
public final class BastionPause {
    private static final int ACCENT = 0xFFFF964C, PANEL = 0xFF161C24, TEXT = 0xFFF6F7FB;
    private static final String PREFS = "bastion.game";
    private static final int[] CAPS = {30, 60, 90, 120};
    private final Activity activity;
    private final SharedPreferences prefs;
    private final TextView[] tabs = new TextView[6];
    private LinearLayout root, panel;
    private ScrollView scroll;
    private int tab;
    private final Map<String, GameHelper> helpers = new LinkedHashMap<>();

    private static native void configure(int walk, int steering, int deadZone, int steerDead);
    private static native int initialGameAudio();
    private static native void configureAudio(int master, int effects, int music);

    public BastionPause(Activity activity) {
        this.activity = activity;
        prefs = activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE);
        applyInput();
        applyAudio();
        applyLight();
    }

    /** Helpers implement and persist their own behaviour. Register on the activity's UI thread. */
    public interface GameHelper {
        boolean isEnabled();
        void setEnabled(boolean enabled);
    }

    public void registerHelper(String title, GameHelper helper) {
        helpers.put(title, helper);
        if (tab == 4 && root.isShown()) select(4);
    }

    private void showHelpers() {
        panel.addView(label("Игровые помощники", 16, TEXT));
        if (helpers.isEmpty()) {
            panel.addView(label("Пока нет доступных помощников.", 14, 0xFFB5C3D5));
            return;
        }
        helpers.forEach((title, helper) -> {
            Switch toggle = new Switch(activity);
            toggle.setText(title);
            toggle.setTextColor(TEXT);
            toggle.setChecked(helper.isEnabled());
            toggle.setOnClickListener(v -> {
                helper.setEnabled(toggle.isChecked());
                toggle.setChecked(helper.isEnabled());
            });
            panel.addView(toggle, -1, dp(48));
        });
    }

    private void applyAudio() {
        if (prefs.contains("gameVolume") || prefs.contains("effectsVolume") || prefs.contains("musicVolume")) {
            configureAudio(prefs.getInt("gameVolume", 100), prefs.getInt("effectsVolume", -1),
                           prefs.getInt("musicVolume", -1));
        }
    }

    private void applyLight() {
        android.view.WindowManager.LayoutParams attrs = activity.getWindow().getAttributes();
        int light = prefs.getInt("light", 0);
        attrs.screenBrightness = light == 0 ? -1f : (light + 1) / 4f;
        activity.getWindow().setAttributes(attrs);
    }

    private static int defaultQuality(Activity activity) {
        ActivityManager manager = activity.getSystemService(ActivityManager.class);
        ActivityManager.MemoryInfo memory = new ActivityManager.MemoryInfo();
        manager.getMemoryInfo(memory);
        if (manager.isLowRamDevice() || memory.totalMem < (4L << 30)) return 0;
        return memory.totalMem >= (7L << 30) ? 2 : 1;
    }

    /** Called from GameActivityBase before native libraries load in the game process. */
    public static void exportGraphics(Activity activity) throws android.system.ErrnoException {
        SharedPreferences prefs = activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE);
        int quality = prefs.getInt("quality", defaultQuality(activity));
        int fps = prefs.getInt("fps", quality == 0 ? 0 : 1);
        android.system.Os.setenv("BASTION_TEXTURES", Integer.toString(quality), true);
        android.system.Os.setenv("BASTION_FPS", Integer.toString(CAPS[Math.max(0, Math.min(3, fps))]), true);
        android.system.Os.setenv("BASTION_MISSING", prefs.getInt("missing", 1) == 1 ? "1" : "0", true);
        android.system.Os.setenv("BASTION_ICONS", prefs.getInt("icons", 1) == 1 ? "1" : "0", true);
        android.system.Os.setenv("BASTION_GRADE", prefs.getInt("grade", 1) == 1 ? "1" : "0", true);
        android.system.Os.setenv("BASTION_GRADE_INTENSITY", Integer.toString(prefs.getInt("intensity", 100)), true);
        android.system.Os.setenv("BASTION_GRADE_SATURATION", Integer.toString(prefs.getInt("saturation", 100)), true);
    }

    private void applyInput() {
        configure(prefs.getInt("walk", 100), prefs.getInt("steer", 100), prefs.getInt("dead", 0), prefs.getInt("steerDead", prefs.getInt("dead", 0)));
    }

    private int dp(int n) {
        return Math.round(n * activity.getResources().getDisplayMetrics().density);
    }

    private GradientDrawable background(int color) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(color);
        bg.setCornerRadius(dp(12));
        return bg;
    }

    private TextView label(String text, int size, int color) {
        TextView view = new TextView(activity);
        view.setText(text);
        view.setTextSize(size);
        view.setTextColor(color);
        view.setGravity(Gravity.CENTER_VERTICAL);
        view.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return view;
    }

    private TextView button(String title, boolean active) {
        TextView view = label(title, 14, active ? PANEL : TEXT);
        view.setBackground(background(active ? ACCENT : PANEL));
        view.setGravity(Gravity.CENTER);
        view.setPadding(dp(10), 0, dp(10), 0);
        view.setSingleLine(true);
        view.setAutoSizeTextTypeUniformWithConfiguration(10, 14, 1, android.util.TypedValue.COMPLEX_UNIT_SP);
        return view;
    }

    private void build() {
        root = new LinearLayout(activity);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER_HORIZONTAL);
        root.setPadding(dp(16), dp(8), dp(16), dp(8));
        LinearLayout strip = new LinearLayout(activity);
        strip.setBackground(background(PANEL));
        strip.setPadding(dp(3), dp(3), dp(3), dp(3));
        String[] titles = {"Карта", "Стик", "Графика", "Звук", "Моды", "Выход"};
        for (int i = 0; i < tabs.length; i++) {
            int index = i;
            tabs[i] = button(titles[i], false);
            tabs[i].setOnClickListener(v -> select(index));
            strip.addView(tabs[i], new LinearLayout.LayoutParams(0, dp(42), 1));
        }
        int width = Math.min(activity.getResources().getDisplayMetrics().widthPixels - dp(32), dp(690));
        root.addView(strip, width, dp(48));
        scroll = new ScrollView(activity);
        scroll.setBackground(background(0xFF10151D));
        panel = new LinearLayout(activity);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setPadding(dp(20), dp(12), dp(20), dp(16));
        scroll.addView(panel);
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(width, 0, 1);
        params.topMargin = dp(6);
        root.addView(scroll, params);
        activity.addContentView(root, new FrameLayout.LayoutParams(-1, -1));
    }

    private void slider(String key, String title, int min, int max, int defaultValue) {
        slider(key, title, min, max, defaultValue, this::applyInput);
    }

    private void slider(String key, String title, int min, int max, int defaultValue, Runnable changed) {
        int initial = Math.max(min, Math.min(max, prefs.getInt(key, defaultValue)));
        TextView value = label(title + "   " + initial + "%", 14, TEXT);
        panel.addView(value);
        SeekBar bar = new SeekBar(activity);
        bar.setContentDescription(title);
        bar.setMax(max - min);
        bar.setProgress(initial - min);
        bar.setProgressTintList(ColorStateList.valueOf(ACCENT));
        bar.setThumbTintList(ColorStateList.valueOf(ACCENT));
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onStartTrackingTouch(SeekBar b) {}
            public void onStopTrackingTouch(SeekBar b) {}
            public void onProgressChanged(SeekBar b, int progress, boolean user) {
                if (!user) return;
                value.setText(title + "   " + (progress + min) + "%");
                prefs.edit().putInt(key, progress + min).apply();
                if (changed != null) changed.run();
            }
        });
        panel.addView(bar, -1, dp(44));
    }

    private void choice(String title, String key, int fallback, String... names) {
        choice(title, key, fallback, null, names);
    }

    private void choice(String title, String key, int fallback, Runnable changed, String... names) {
        panel.addView(label(title, 14, TEXT));
        LinearLayout row = new LinearLayout(activity);
        int selected = prefs.getInt(key, fallback);
        for (int i = 0; i < names.length; i++) {
            int index = i;
            TextView option = button(names[i], i == selected);
            option.setOnClickListener(v -> {
                prefs.edit().putInt(key, index).apply();
                for (int j = 0; j < row.getChildCount(); j++) {
                    TextView item = (TextView) row.getChildAt(j);
                    item.setTextColor(j == index ? PANEL : TEXT);
                    item.setBackground(background(j == index ? ACCENT : PANEL));
                }
                if (changed != null) changed.run();
            });
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(0, dp(44), 1);
            params.setMargins(dp(2), dp(6), dp(2), dp(12));
            row.addView(option, params);
        }
        panel.addView(row);
    }

    private void select(int index) {
        tab = index;
        root.setClickable(index != 0);
        root.setBackgroundColor(index == 0 ? 0 : 0xD0080C11);
        for (int i = 0; i < tabs.length; i++) {
            tabs[i].setTextColor(index == i ? PANEL : TEXT);
            tabs[i].setBackground(background(index == i ? ACCENT : PANEL));
        }
        scroll.setVisibility(index == 0 ? View.GONE : View.VISIBLE);
        panel.removeAllViews();
        scroll.scrollTo(0, 0);
        if (index == 0) return;
        if (index == 3) {
            int levels = initialGameAudio();
            if (levels >= 0) {
                slider("gameVolume", "Общая громкость игры", 0, 100, 100, this::applyAudio);
                slider("effectsVolume", "Эффекты", 0, 100, levels & 255, this::applyAudio);
                slider("musicVolume", "Музыка и радио", 0, 100, levels >> 8, this::applyAudio);
            } else {
                panel.addView(label("Настройки звука игры пока недоступны.", 14, 0xFFB5C3D5));
            }
            panel.addView(label("Громкость мультимедиа устройства", 16, TEXT));
            android.media.AudioManager mixer = activity.getSystemService(android.media.AudioManager.class);
            SeekBar volume = new SeekBar(activity);
            volume.setContentDescription("Мультимедиа устройства");
            volume.setMax(mixer.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC));
            volume.setProgress(mixer.getStreamVolume(android.media.AudioManager.STREAM_MUSIC));
            volume.setEnabled(!mixer.isVolumeFixed());
            volume.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
                public void onStartTrackingTouch(SeekBar b) {}
                public void onStopTrackingTouch(SeekBar b) {}
                public void onProgressChanged(SeekBar b, int level, boolean user) {
                    if (user) mixer.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, level, 0);
                }
            });
            panel.addView(volume, -1, dp(44));
            TextView sound = button("Открыть системный микшер", false);
            sound.setOnClickListener(v -> {
                android.media.AudioManager audio = activity.getSystemService(android.media.AudioManager.class);
                audio.adjustStreamVolume(android.media.AudioManager.STREAM_MUSIC,
                    android.media.AudioManager.ADJUST_SAME, android.media.AudioManager.FLAG_SHOW_UI);
            });
            panel.addView(sound, -1, dp(48));
            return;
        }
        if (index == 4) {
            showHelpers();
            return;
        }
        if (index == 5) {
            panel.addView(label("Завершить игру и вернуться в лаунчер?", 16, TEXT));
            TextView quit = button("Выйти из игры", true);
            quit.setOnClickListener(v -> activity.finish());
            panel.addView(quit, -1, dp(48));
            return;
        }
        panel.addView(label(index == 1 ? "BASTION   /   ОТКЛИК СТИКА" : "BASTION   /   ИЗОБРАЖЕНИЕ", 12, ACCENT), -1, dp(32));
        if (index == 1) {
            slider("walk", "Движение пешком", 50, 150, 100);
            slider("steer", "Чувствительность руля", 50, 150, 100);
            slider("dead", "Мёртвая зона пешком", 0, 25, 0);
            slider("steerDead", "Мёртвая зона руля", 0, 25, prefs.getInt("dead", 0));
            TextView reset = button("Сбросить управление", false);
            reset.setOnClickListener(v -> {
                prefs.edit().remove("walk").remove("steer").remove("dead").remove("steerDead").apply();
                applyInput();
                select(1);
            });
            panel.addView(reset, -1, dp(44));
        } else {
            int quality = defaultQuality(activity);
            panel.addView(label("Настройки графики применятся при следующем запуске игры.", 13, 0xFFB5C3D5));
            choice("Цвет текстур Bastion", "grade", 1, () -> select(2), "Оригинал", "Ремастер");
            if (prefs.getInt("grade", 1) == 1) {
                slider("intensity", "Интенсивность коррекции", 0, 200, 100, null);
                slider("saturation", "Насыщенность", 0, 200, 100, null);
            }
            choice("Детализация текстур Bastion", "quality", quality, "Экономия", "Баланс", "Высокая");
            choice("Предел частоты кадров", "fps", quality == 0 ? 0 : 1, "30", "60", "90", "120");
            choice("Пропавшие текстуры", "missing", 1, "Как в игре", "Показать красным");
            panel.addView(label("BASTION   /   ИНТЕРФЕЙС", 12, ACCENT), -1, dp(32));
            choice("Иконки игровых текстур", "icons", 1, "Стандарт", "Bastion");
            choice("Яркость экрана", "light", 0, this::applyLight, "Авто", "50%", "75%", "100%");
        }
    }

    public void setPaused(boolean paused) {
        if (!paused) {
            applyLight();
            applyAudio();
        }
        if (paused && root == null) build();
        if (root == null) return;
        if (paused) {
            root.bringToFront();
            select(0);
        }
        root.setVisibility(paused ? View.VISIBLE : View.GONE);
    }

    public boolean back(android.view.KeyEvent event) {
        if (event.getKeyCode() != android.view.KeyEvent.KEYCODE_BACK || root == null || !root.isShown() || tab == 0) return false;
        if (event.getAction() == android.view.KeyEvent.ACTION_UP) select(0);
        return true;
    }
}
