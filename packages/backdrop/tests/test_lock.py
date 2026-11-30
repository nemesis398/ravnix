"""backdrop render lock: the wallpaper without its facts.

The lock image is the wallpaper as it is before the facts are drawn on it: the
same picture, the same marks, the same NixOS logo and the same tool logos in
the same places, and none of the facts (the user, the host, the uptime, the
battery), so that none of them can be read on a locked screen. `backdrop
wallpaper` draws it in the same pass as the wallpaper, from the same facts, so
the two agree; lock-args only names it."""

import numpy as np

from conftest import (
    H,
    LOGO_DARK,
    LOGO_LIGHT,
    MARK_REACH,
    RING_INNER,
    S,
    W,
    bbox,
    blobs,
    load_png,
    not_base,
    reach,
    rgb,
    tinted,
    where,
    window,
)

# swaylock's ring is 110 px out and 10 px thick (modules/desktop/swaylock.nix),
# so it covers 105 to 115 px from the center, in logical px.
RING_OUTER = 115


def facts_diff(wall, lock):
    """The mask of the pixels where the wallpaper and the lock differ."""
    return np.any(wall != lock, axis=-1)


def test_the_lock_is_the_wallpaper_without_the_facts(lab):
    lab.write_config(tools=lab.logos("bar", "disc", "tri", "bar", "disc"))
    wall, _ = lab.render("wall")
    lock, proc = lab.render("lock")
    assert lab.journal(proc) == []
    diff = facts_diff(wall, lock)
    assert diff.sum() > 5000, "the facts are still on the lock"
    # Where they differ, the lock is the background: the facts are gone and
    # nothing else is.
    assert (lock[diff] == rgb("base")).all()
    # The facts sit right of the NixOS logo, top right; everything else, the
    # logo among it, is the wallpaper's to the pixel.
    logo = bbox(where(wall[: int(0.40 * H)], rgb(LOGO_LIGHT)) & ~diff[: int(0.40 * H)])
    x0, y0, x1, y1 = bbox(diff)
    assert x0 >= logo[2], "the lock lost part of the NixOS logo"
    assert y1 <= 0.40 * H and x0 >= W // 2


def test_the_lock_keeps_the_marks_the_logo_and_the_tools(lab):
    lab.write_config(tools=lab.logos("bar", "disc", "tri", "bar", "disc"))
    lock, _ = lab.render("lock")
    # The phyllon mark top left, the NixOS logo top right, the ravnix mark in
    # the middle.
    assert where(lock[: int(0.40 * H), : int(0.45 * W)], rgb("mauve")).sum() > 3000
    assert where(lock[: int(0.40 * H), W // 2 :], rgb(LOGO_LIGHT)).sum() > 20000
    center = window(lock, cx=W / 2, cy=H / 2, half=130 * S)
    assert where(lock, rgb("mauve"))[center].sum() > 3000
    # All five tool logos, in the two Surface grays.
    grays = where(lock, rgb("surface1")) | where(lock, rgb("surface2"))
    assert len(blobs(grays)) == 5, blobs(grays)


def test_the_place_of_the_facts_is_empty_on_the_lock(wall, lock):
    # Right of the NixOS logo, as far down as the facts go, the wallpaper has
    # text and the lock has nothing at all (no tool logo goes there either).
    top = slice(0, int(0.40 * H))
    # Both colors of the arms: on the lock, no key and no swatch shares them.
    arms = where(lock[top, W // 2 :], rgb(LOGO_DARK)) | where(lock[top, W // 2 :], rgb(LOGO_LIGHT))
    right = W // 2 + bbox(arms)[2] + 2  # past its antialiased edge
    text = bbox(tinted(wall[top, right:], rgb("text"), rgb("base")))
    assert text is not None, "no facts on the wallpaper"
    area = slice(0, text[3] + 1), slice(right, W)
    assert not_base(wall[area]).sum() > 5000
    assert not not_base(lock[area]).any()


def test_nothing_runs_under_swaylocks_ring(lock):
    # Inside the ring's outer edge there is the ravnix mark and nothing else,
    # and the mark stays inside the ring's inner edge.
    near = window(lock, cx=W / 2, cy=H / 2, half=(RING_OUTER + 40) * S)
    ys, xs = np.nonzero(not_base(lock) & near)
    d = np.hypot(xs - W / 2, ys - H / 2)
    assert d.max() <= RING_INNER * S or d[d > RING_INNER * S].min() > RING_OUTER * S
    assert reach(not_base(lock) & window(lock, cx=W / 2, cy=H / 2, half=RING_OUTER * S), W / 2, H / 2) >= (
        0.93 * MARK_REACH * S
    )


def test_wallpaper_draws_the_lock_image_from_the_same_facts(lab):
    lab.write_config(tools=lab.logos("bar", "disc", "tri"))
    lab.run("wallpaper")
    [cached] = (lab.cache / "backdrop").glob("lock-*.png")
    rendered, _ = lab.render("lock")
    assert (load_png(cached) == rendered).all()


def test_wallpaper_replaces_a_bare_lock_image(lab):
    # A lock in a fresh cache gets the bare image, which needs no facts; the
    # next wallpaper puts the whole lock image in its place.
    first = lab.run("lock-args").stdout.splitlines()[1].split(":", 1)[1]
    assert not where(load_png(first), rgb(LOGO_LIGHT)).any()
    lab.run("wallpaper")
    second = lab.run("lock-args").stdout.splitlines()[1].split(":", 1)[1]
    assert second == first
    assert where(load_png(second), rgb(LOGO_LIGHT)).sum() > 20000


def test_lock_args_never_ask_for_the_facts(lab):
    # lock-args has 2 s inside lock-screen: with no lock image cached, it draws
    # the bare one, which runs no fastfetch. A missing facts file would say so
    # on stderr if it were read.
    lab.extra_env["BACKDROP_FACTS"] = str(lab.work / "does-not-exist")
    proc = lab.run("lock-args")
    assert lab.journal(proc) == []


def test_lock_args_leave_the_wallpapers_lock_image_alone(lab):
    # The bare image is only ever written where there is none: once the
    # wallpaper has drawn the lock image, lock-args do not put it back.
    lab.run("wallpaper")
    [cached] = (lab.cache / "backdrop").glob("lock-*.png")
    before = cached.read_bytes()
    lab.run("lock-args")
    assert cached.read_bytes() == before
