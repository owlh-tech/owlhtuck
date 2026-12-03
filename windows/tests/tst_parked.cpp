#include "../src/ParkedFrames.h"

#include <QTest>

using Parked::Queue;
using Parked::Verdict;

// ParkedFrames: when the frame of a packaged app counts as parked (its app
// closed, the frame kept), and when it is looked at.
class TestParked : public QObject
{
    Q_OBJECT

    static constexpr long Ok = 0;
    static constexpr long NotFound = long(0x8002802BL);      // TYPE_E_ELEMENTNOTFOUND
    static constexpr long Disconnected = long(0x80010108L);  // RPC_E_DISCONNECTED
    static constexpr long InputSync = long(0x8001010DL);     // RPC_E_CANTCALLOUT_ININPUTSYNCCALL

    Queue q;

    // The looks due at `now`, all answered `v`: how many were reported parked.
    int look(long long now, Verdict v)
    {
        int n = 0;
        for (const auto &a : q.due(now)) n += q.settle(a.h, a.gen, v, now);
        return n;
    }

private slots:
    void init() { q = Queue(); }

    // ── What one look says ──────────────────────────────────────────────

    void a_window_that_is_not_cloaked_is_nothing_to_ask_about()
    {
        QCOMPARE(Parked::verdict(false, Ok, false), Verdict::Gone);
        QCOMPARE(Parked::verdict(false, NotFound, true), Verdict::Gone);
    }

    void a_cloaked_frame_the_desktops_do_not_know_is_parked()
    {
        QCOMPARE(Parked::verdict(true, NotFound, true), Verdict::Parked);
        QCOMPARE(Parked::verdict(true, Ok, true), Verdict::Parked);     // named, as no desktop
    }

    void a_cloaked_frame_on_another_desktop_is_not()
    {
        QCOMPARE(Parked::verdict(true, Ok, false), Verdict::Placed);
    }

    // A manager that can't answer says nothing about the window: taking that
    // for parked is what made every window new again on a desktop switch.
    void a_failed_call_says_nothing()
    {
        QCOMPARE(Parked::verdict(true, Disconnected, true), Verdict::Unknown);
        QCOMPARE(Parked::verdict(true, InputSync, true), Verdict::Unknown);
    }

    // ── When it is looked at ────────────────────────────────────────────

    void nothing_waits_at_first()
    {
        QCOMPARE(q.next(), -1LL);
        QVERIFY(q.due(100000).empty());
        QVERIFY(q.empty());
    }

    void a_frame_is_looked_at_a_moment_after_it_is_asked_about()
    {
        q.ask(7, 1, 1000);
        QCOMPARE(q.next(), 1000 + Queue::First);
        QVERIFY(q.due(1000 + Queue::First - 1).empty());
        const auto due = q.due(1000 + Queue::First);
        QCOMPARE(int(due.size()), 1);
        QCOMPARE(due[0].h, Queue::Key(7));
        QCOMPARE(due[0].gen, 1u);
    }

    void asked_again_while_it_waits_changes_nothing()
    {
        q.ask(7, 1, 1000);
        q.ask(7, 1, 1200);
        q.ask(7, 1, 5000);
        QCOMPARE(q.next(), 1000 + Queue::First);
    }

    void parked_takes_two_looks_in_a_row()
    {
        q.ask(7, 1, 0);
        long long t = Queue::First;
        QCOMPARE(look(t, Verdict::Parked), 0);
        QCOMPARE(q.next(), t + Queue::Confirm);
        QVERIFY(q.due(t + Queue::Confirm - 1).empty());
        t += Queue::Confirm;
        QCOMPARE(look(t, Verdict::Parked), 1);
        QVERIFY(q.empty());                              // reported once, and done with
    }

    // On its way between desktops, or closed and not yet taken off its
    // desktop: one look that says parked between looks that don't is not it.
    void a_look_that_says_no_starts_the_count_again()
    {
        q.ask(7, 1, 0);
        long long t = q.next();
        QCOMPARE(look(t, Verdict::Parked), 0);
        t = q.next();
        QCOMPARE(look(t, Verdict::Placed), 0);
        t = q.next();
        QCOMPARE(look(t, Verdict::Parked), 0);
        t = q.next();
        QCOMPARE(look(t, Verdict::Parked), 1);
    }

    void a_frame_on_a_desktop_is_looked_at_a_few_times_further_apart_then_left()
    {
        q.ask(7, 1, 0);
        long long t = q.next(), gap = Queue::Retry;
        for (int i = 1; i < Queue::Tries; ++i) {
            QCOMPARE(look(t, Verdict::Placed), 0);
            QCOMPARE(q.next(), t + gap);
            t += gap;
            gap *= 2;
        }
        QCOMPARE(look(t, Verdict::Placed), 0);
        QVERIFY(q.empty());
        // Asked about again (the keyboard moved), it is looked at afresh.
        q.ask(7, 1, t + 10);
        QCOMPARE(q.next(), t + 10 + Queue::First);
    }

    void a_manager_that_cannot_say_never_makes_a_frame_parked()
    {
        q.ask(7, 1, 0);
        for (int i = 0; i < Queue::Tries; ++i) QCOMPARE(look(q.next(), Verdict::Unknown), 0);
        QVERIFY(q.empty());
    }

    void a_frame_uncloaked_or_gone_is_dropped()
    {
        q.ask(7, 1, 0);
        QCOMPARE(look(q.next(), Verdict::Parked), 0);
        QCOMPARE(look(q.next(), Verdict::Gone), 0);
        QVERIFY(q.empty());
    }

    // Uncloaked and cloaked again while a look was under way: the answer
    // belongs to the cloaking before, and the new one starts from nothing.
    void an_answer_to_an_older_cloaking_is_dropped()
    {
        q.ask(7, 1, 0);
        const long long t = q.next();
        QCOMPARE(look(t, Verdict::Parked), 0);
        const auto due = q.due(q.next());
        QCOMPARE(int(due.size()), 1);
        q.ask(7, 2, t + 600);                            // meanwhile
        QVERIFY(!q.settle(due[0].h, due[0].gen, Verdict::Parked, t + 610));
        QCOMPARE(q.next(), t + 600 + Queue::First);
        QCOMPARE(look(q.next(), Verdict::Parked), 0);    // the first of its own two
        QCOMPARE(look(q.next(), Verdict::Parked), 1);
    }

    // A desktop switch cloaks every frame on it at once: each on its own.
    void frames_are_judged_one_by_one()
    {
        q.ask(1, 1, 0);
        q.ask(2, 2, 0);
        q.ask(3, 3, 100);
        const long long t = Queue::First;
        auto due = q.due(t);
        QCOMPARE(int(due.size()), 2);
        for (const auto &a : due) QVERIFY(!q.settle(a.h, a.gen, a.h == 1 ? Verdict::Parked : Verdict::Placed, t));
        int parked = 0;
        Queue::Key which = 0;
        for (long long now = t; !q.empty() && now < 60000; now += 50) {
            for (const auto &a : q.due(now)) {
                if (q.settle(a.h, a.gen, a.h == 1 ? Verdict::Parked : Verdict::Placed, now)) { ++parked; which = a.h; }
            }
        }
        QVERIFY(q.empty());
        QCOMPARE(parked, 1);
        QCOMPARE(which, Queue::Key(1));
    }

    void an_answer_for_a_frame_no_longer_waiting_is_dropped()
    {
        QVERIFY(!q.settle(9, 1, Verdict::Parked, 0));
        QVERIFY(q.empty());
    }
};

QTEST_APPLESS_MAIN(TestParked)
#include "tst_parked.moc"
