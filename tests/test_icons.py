import pytest

from touchstone.icons import best


@pytest.mark.parametrize(
    ("files", "icon"),
    [
        (["public/icon-512.png", "app/apple-icon.png"], "app/apple-icon.png"),
        (["public/apple-touch-icon-old.png", "public/icon-192.png"], "public/icon-192.png"),
        (
            [
                "a/AppIcon.appiconset/dark.png",
                "a/AppIcon.appiconset/mac-16@1x.png",
                "a/AppIcon.appiconset/icon.png",
                "web/apple-touch-icon.png",
            ],
            "a/AppIcon.appiconset/icon.png",
        ),
        (
            ["docs/brand/thing-app-icon-512.png", "docs/logo.png"],
            "docs/brand/thing-app-icon-512.png",
        ),
        (["IconNight/icon.png", "IconDefault.imageset/icon.png"], "IconDefault.imageset/icon.png"),
        (["public/icon-maskable-512.png", "public/favicon-32.png", "icon.svg"], None),
        (["tests/icon.png", "node_modules/x/icon.png", "src/lexicon.png"], None),
    ],
)
def test_the_icon_of_the_product_is_found(files, icon):
    assert best((path, 1000) for path in files) == icon


def test_artwork_is_no_icon():
    assert best([("icon.png", 3_000_000)]) is None
