{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @shapes-<width>@ scenario for apecs 0.10.1, tuned.
--
-- See @SparseBench.hs@ for the rationale: this column previously used the
-- default 'Map' store (an @IntMap@ per component), which measured the cost of
-- the untuned default. Here each component sits in the cache store that fits
-- its representation:
--
-- * @f32x2@ and @f32x4@ use 'UCache', which stores the value directly in an
--   unboxed vector;
-- * @f32x8@ uses 'SCache', because @vector@ has no 'U.Unbox' instance for an
--   eight-tuple. The component is a flat record with a hand-written 'Storable'
--   instance, which is exactly what a user of an eight-float component would
--   write.
--
-- All three worlds hold 1000 entities, and every cache capacity is 1024, so
-- the tag scan is proportional to the data rather than to an arbitrary limit.
--
-- Three separate worlds, one per component width, so each row does only the
-- work its width implies — not 3000 entities with three pairs of components.
module Main (main) where

import Apecs
import Control.Monad (replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import Foreign
import System.Environment (getArgs)
import Text.Printf (printf)

newtype P2 = P2 (Float, Float) deriving (Show)
newtype instance U.Vector P2 = V_P2 (U.Vector (Float, Float))
newtype instance U.MVector s P2 = MV_P2 (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector P2
deriving newtype instance G.Vector U.Vector P2
instance U.Unbox P2
instance Component P2 where type Storage P2 = UCache 1024 (Map P2)

newtype V2 = V2 (Float, Float) deriving (Show)
newtype instance U.Vector V2 = V_V2 (U.Vector (Float, Float))
newtype instance U.MVector s V2 = MV_V2 (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V2
deriving newtype instance G.Vector U.Vector V2
instance U.Unbox V2
instance Component V2 where type Storage V2 = UCache 1024 (Map V2)

newtype P4 = P4 (Float, Float, Float, Float) deriving (Show)
newtype instance U.Vector P4 = V_P4 (U.Vector (Float, Float, Float, Float))
newtype instance U.MVector s P4 = MV_P4 (U.MVector s (Float, Float, Float, Float))
deriving newtype instance GM.MVector U.MVector P4
deriving newtype instance G.Vector U.Vector P4
instance U.Unbox P4
instance Component P4 where type Storage P4 = UCache 1024 (Map P4)

newtype V4 = V4 (Float, Float, Float, Float) deriving (Show)
newtype instance U.Vector V4 = V_V4 (U.Vector (Float, Float, Float, Float))
newtype instance U.MVector s V4 = MV_V4 (U.MVector s (Float, Float, Float, Float))
deriving newtype instance GM.MVector U.MVector V4
deriving newtype instance G.Vector U.Vector V4
instance U.Unbox V4
instance Component V4 where type Storage V4 = UCache 1024 (Map V4)

-- | Eight floats, stored through 'SCache'. @vector@ has no 'U.Unbox' instance
-- for an eight-tuple, so a Storable record is the portable tuned choice.
data P8 = P8 !Float !Float !Float !Float !Float !Float !Float !Float
  deriving (Show)
instance Storable P8 where
  sizeOf _ = 32
  alignment _ = 4
  peek p =
    P8
      <$> peekByteOff p 0
      <*> peekByteOff p 4
      <*> peekByteOff p 8
      <*> peekByteOff p 12
      <*> peekByteOff p 16
      <*> peekByteOff p 20
      <*> peekByteOff p 24
      <*> peekByteOff p 28
  poke p (P8 a b c d e f g h) =
    pokeByteOff p 0 a
      >> pokeByteOff p 4 b
      >> pokeByteOff p 8 c
      >> pokeByteOff p 12 d
      >> pokeByteOff p 16 e
      >> pokeByteOff p 20 f
      >> pokeByteOff p 24 g
      >> pokeByteOff p 28 h
instance Component P8 where type Storage P8 = SCache 1024 (Map P8)

data V8 = V8 !Float !Float !Float !Float !Float !Float !Float !Float
  deriving (Show)
instance Storable V8 where
  sizeOf _ = 32
  alignment _ = 4
  peek p =
    V8
      <$> peekByteOff p 0
      <*> peekByteOff p 4
      <*> peekByteOff p 8
      <*> peekByteOff p 12
      <*> peekByteOff p 16
      <*> peekByteOff p 20
      <*> peekByteOff p 24
      <*> peekByteOff p 28
  poke p (V8 a b c d e f g h) =
    pokeByteOff p 0 a
      >> pokeByteOff p 4 b
      >> pokeByteOff p 8 c
      >> pokeByteOff p 12 d
      >> pokeByteOff p 16 e
      >> pokeByteOff p 20 f
      >> pokeByteOff p 24 g
      >> pokeByteOff p 28 h
instance Component V8 where type Storage V8 = SCache 1024 (Map V8)

makeWorld "World2" [''P2, ''V2]
makeWorld "World4" [''P4, ''V4]
makeWorld "World8" [''P8, ''V8]

nEntity, reps, nRuns :: Int
nEntity = 1000
reps = 200
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral nEntity

run2 :: String -> World2 -> IO ()
run2 label w = do
  let step = runSystem (cmap (\(V2 (vx, vy), P2 (px, py)) -> P2 (px + vx, py + vy))) w
  step
  P2 (x, _) <- runSystem (get (Entity 0)) w
  printf "  %-8s after 1 join: [0,0]=%.0f\n" label x
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

run4 :: String -> World4 -> IO ()
run4 label w = do
  let step = runSystem
               (cmap (\(V4 (a, b, c, d), P4 (x, y, z, w')) ->
                        P4 (x + a, y + b, z + c, w' + d))) w
  step
  P4 (x, _, _, _) <- runSystem (get (Entity 0)) w
  printf "  %-8s after 1 join: [0,0]=%.0f\n" label x
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

run8 :: String -> World8 -> IO ()
run8 label w = do
  let step = runSystem
               (cmap (\(V8 a b c d e f g h, P8 x y z w p q r s) ->
                        P8 (x + a) (y + b) (z + c) (w + d) (p + e) (q + f) (r + g) (s + h))) w
  step
  P8 x _ _ _ _ _ _ _ <- runSystem (get (Entity 0)) w
  printf "  %-8s after 1 join: [0,0]=%.0f\n" label x
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

build2 :: IO World2
build2 = do
  w <- initWorld2
  runSystem (replicateM_ nEntity (newEntity_ (P2 (0, 0), V2 (1, 0.5)))) w
  pure w

build4 :: IO World4
build4 = do
  w <- initWorld4
  runSystem (replicateM_ nEntity (newEntity_ (P4 (0, 0, 0, 0), V4 (1, 0.5, 1, 0.5)))) w
  pure w

build8 :: IO World8
build8 = do
  w <- initWorld8
  runSystem
    (replicateM_ nEntity
       (newEntity_ (P8 0 0 0 0 0 0 0 0, V8 1 0.5 1 0.5 1 0.5 1 0.5)))
    w
  pure w

main :: IO ()
main = do
  as <- getArgs
  let which = case as of (x : _) -> x; _ -> "all"
      want l = which == "all" || which == l
  putStrLn "apecs 0.10.1 (UCache / SCache stores), 1000 entities, position += velocity:"
  if want "f32x2" then build2 >>= run2 "f32x2" else pure ()
  if want "f32x4" then build4 >>= run4 "f32x4" else pure ()
  if want "f32x8" then build8 >>= run8 "f32x8" else pure ()
