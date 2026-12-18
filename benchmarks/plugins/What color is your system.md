# What color is your system

When thinking about colors, the first think that comes to my mind is a rainbow. But no one cares
So after there great articles about async/sync functions and all the coloring stuff, I though we could aply it to a domain no one really checks on: **game's system**

Why would a game system need a color ? like is one async, another one sync ? Well yes and no.
Yes because there are async and sync system, No because it's trivially solved through dependency graphs and CPS so it's not the subject.

I'm talking about system's steps, and mostly 2 categories:

- **Recursive systems**: Those are systems whose state depends on their previous state, those are mostly fixed steps systems
- **Non Recursive systems**: Thos are systems whose state don't depends on their previous state

Why does it matter ? Non recursive system on lag can instantaneously actualize their state without caring about what happened before while recursive one have to play their whole steps.

After much thoughs, I think those are just fixed steps systems.
Systems that should run after a fixed amount of time (like physics) and on lags, have to keep up with the steps, where varaible steps system doesn't care.

That semantic is important as a fixed steps systems are viral in the dependency graph as they make they dependencies and providers fixed too.
A semantic similar to the async/sync problem, but with the hard part that we are unable make a fixed steps function a variable steps one... alone

Like let's look at the problem
A physic system run, there is a lag, it has 3 steps to do, and soon will enter spiral of death.
We have no way to make it run faster or just jum it to the last state without allowing bad things.

So what we can do is just simply... toss the excedent time, clamp it to a fixed value that way the game don't fly or stuffs, but stay within bounds.

On networks it's a bit more delicate and requires more care but hey, the main point hold, since the server is the source of truth, classic double buffering.

Why does this matter for cruise ? Because we can tell a system to run multiple time per frame, make it know that and stuff