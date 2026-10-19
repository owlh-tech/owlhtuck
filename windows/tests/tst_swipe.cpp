#include "../src/SwipeRecognizer.h"

#include <QTest>

// SwipeRecognizer: when 3 fingers make a swipe, and when they don't.
class TestSwipe : public QObject
{
    Q_OBJECT

    using F = SwipeRecognizer::Finger;
    SwipeRecognizer r;
    long long t = 0;

    // Three fingers side by side, their centre at (cx, cy) mm.
    static std::vector<F> three(double cx, double cy, unsigned base = 1)
    {
        return { { base, cx - 20, cy }, { base + 1, cx, cy }, { base + 2, cx + 20, cy } };
    }
    std::optional<SwipeRecognizer::Swipe> feed(const std::vector<F> &f, int dt = 7)
    {
        t += dt;
        return r.feed(f, t);
    }
    // Down at (60, 40), moved by (dx, dy) in `steps` frames, then lifted at
    // once. What the lift fired.
    std::optional<SwipeRecognizer::Swipe> swipe(double dx, double dy, int steps = 20)
    {
        for (int i = 0; i <= steps; i++) {
            auto s = feed(three(60 + dx * i / steps, 40 + dy * i / steps));
            if (s) return s;
        }
        return feed({});
    }

private slots:
    void init()
    {
        r = SwipeRecognizer();
        t = 1000;
    }

    void left_and_right()
    {
        auto s = swipe(-30, 0);
        QVERIFY(s);
        QVERIFY(s->left);
        QCOMPARE(qRound(s->dx), -30);
        QCOMPARE(qRound(s->dy), 0);
        s = swipe(25, -10);
        QVERIFY(s);
        QVERIFY(!s->left);
        QCOMPARE(qRound(s->dx), 25);
        QCOMPARE(qRound(s->dy), -10);
    }

    void short_vertical_and_steep()
    {
        QVERIFY(!swipe(-9, 0));
        QVERIFY(!swipe(0, -30));
        QVERIFY(!swipe(10, 20));    // 63° from horizontal
        QVERIFY(swipe(20, 30));     // 56°
    }

    void fourth_finger_spoils()
    {
        feed(three(60, 40));
        feed(three(50, 40));
        auto four = three(45, 40);
        four.push_back({ 9, 90, 50 });
        feed(four);
        feed(three(30, 40));
        QVERIFY(!feed({}));
    }

    // Fingers leave one by one: the swipe fires on the first lift, and the
    // two left down never start anything.
    void lifting_one_by_one()
    {
        for (int i = 0; i <= 20; i++) feed(three(60 - 1.5 * i, 40));
        auto two = three(30, 40);
        two.pop_back();
        QVERIFY(feed(two));
        QVERIFY(!feed({ two[0] }));
        QVERIFY(!feed(three(30, 40)));   // a finger back down: not armed yet
        QVERIFY(!feed({ two[0] }));
        QVERIFY(!feed({}));
        QVERIFY(swipe(-30, 0));          // after a full lift it is
    }

    // Fingers land one after another: fine within 200 ms of the first.
    void staggered_landing()
    {
        auto f = three(60, 40);
        feed({ f[0] });
        feed({ f[0], f[1] }, 80);
        feed(f, 80);
        for (int i = 1; i <= 20; i++) feed(three(60 - 1.5 * i, 40));
        QVERIFY(feed({}));
    }

    // A third finger added to a scroll that has been going on: never a swipe.
    void scroll_plus_a_finger()
    {
        auto f = three(60, 40);
        for (int i = 0; i < 40; i++) feed({ { f[0].id, f[0].x - i, 40 }, { f[1].id, f[1].x - i, 40 } });
        for (int i = 0; i <= 20; i++) feed(three(20 - 1.5 * i, 40));
        QVERIFY(!feed({}));
        QVERIFY(swipe(-30, 0));
    }

    // A gap in the reports (a lost lift) cancels; the next frame starts over.
    void gap_cancels()
    {
        for (int i = 0; i <= 20; i++) feed(three(60 - 1.5 * i, 40));
        QVERIFY(!feed({ three(30, 40)[0] }, SwipeRecognizer::GapMs + 1));
        QVERIFY(!feed({}));
        QVERIFY(swipe(30, 0));
    }

    // A finger swapped for another mid-swipe: its jump is not movement.
    void new_ids_dont_jump()
    {
        for (int i = 0; i <= 10; i++) feed(three(60 - 2 * i, 40));
        auto f = three(40, 40);
        f[2] = { 7, 100, 70 };
        feed(f);
        for (int i = 1; i <= 5; i++) {
            f[0].x -= 2; f[1].x -= 2; f[2].x -= 2;
            feed(f);
        }
        auto s = feed({});
        QVERIFY(s);
        QCOMPARE(qRound(s->dx), -30);
        QCOMPARE(qRound(s->dy), 0);
    }
};

QTEST_APPLESS_MAIN(TestSwipe)
#include "tst_swipe.moc"
