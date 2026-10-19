#include "../src/ShakeDetector.h"

#include <QTest>

// ShakeDetector: what counts as shaking a dragged window.
class TestShake : public QObject
{
    Q_OBJECT

    ShakeDetector d;
    long long t = 0;
    int x = 500, y = 500;

    // Move by (dx, dy) over `steps` ticks of 16 ms. True if a shake fired.
    bool move(int dx, int dy = 0, int steps = 4)
    {
        bool fired = false;
        int x0 = x, y0 = y;
        for (int i = 1; i <= steps; i++) {
            t += 16;
            x = x0 + dx * i / steps;
            y = y0 + dy * i / steps;
            fired |= d.feed(x, y, t, ShakeDetector::MinLeg);
        }
        return fired;
    }
    // `n` legs of `len` px, left and right in turn, then one more to turn.
    bool shake(int n, int len = 100, int dy = 0, int steps = 4)
    {
        bool fired = false;
        for (int i = 0; i < n + 1; i++) fired |= move(i % 2 ? len : -len, i % 2 ? dy : -dy, steps);
        return fired;
    }

private slots:
    void init()
    {
        d = ShakeDetector();
        t = 10000;
        x = y = 500;
        d.begin(x, y);
    }

    void four_reversals_shake()
    {
        QVERIFY(!shake(3));
        init();
        QVERIFY(shake(4));
    }

    void legs_too_short()
    {
        QVERIFY(!shake(6, 50));
        init();
        // A short wiggle in the middle breaks the chain.
        move(-100); move(100); move(-100); move(30); move(-30); move(100); move(-100);
        QVERIFY(!move(100));
    }

    void too_slow()
    {
        QVERIFY(!shake(4, 100, 0, 16));   // each leg 256 ms: 4 reversals don't fit in 700 ms
    }

    void too_vertical()
    {
        QVERIFY(!shake(4, 100, 60));
        init();
        QVERIFY(shake(4, 100, 40));
    }

    void cooldown_outlasts_the_drag()
    {
        QVERIFY(shake(4));
        d.begin(x, y);
        QVERIFY(!shake(4));               // within 1 s
        t += 1000;
        d.begin(x, y);
        QVERIFY(shake(4));
    }

    void a_plain_drag_never_shakes()
    {
        for (int i = 0; i < 50; i++) QVERIFY(!move(i % 7 == 0 ? -1 : 20, 3));
    }
};

QTEST_APPLESS_MAIN(TestShake)
#include "tst_shake.moc"
