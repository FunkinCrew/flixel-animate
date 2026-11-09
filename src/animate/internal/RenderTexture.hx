package animate.internal;

import flixel.FlxCamera;
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.graphics.FlxGraphic;
import flixel.graphics.frames.FlxFrame;
import flixel.math.FlxMatrix;
import flixel.system.FlxAssets.FlxShader;
import flixel.util.FlxDestroyUtil;
import openfl.Lib;
import openfl.display.BitmapData;
import openfl.display.BlendMode;
import openfl.display.Context3DRenderer;
import openfl.geom.ColorTransform;
import openfl.geom.Matrix;
import openfl.display3D.Context3DBlendTarget;

@:access(flixel.FlxCamera)
@:access(flixel.graphics.FlxGraphic)
@:access(openfl.display.BitmapData)
@:access(openfl.display.DisplayObjectContainer)
@:access(openfl.display.Context3DRenderer)
@:access(openfl.display3D.Context3D)
@:access(openfl.display3D.textures.TextureBase)
@:access(openfl.geom.ColorTransform)
class RenderTexture implements IFlxDestroyable
{
	public var antialiasing:Bool = false;
	public var graphic:FlxGraphic;
	public var graphicKey:String = '';

	var _renderer:Context3DRenderer;
	var _bitmaps:Map<String, BitmapData>;
	var _currentBitmap:BitmapData;
	var _camera:FlxCamera;
	var _matrix:FlxMatrix;
	var _frame:FlxFrame;

	public function new(width:Int, height:Int, ?graphicKey:String):Void
	{
		this.graphicKey = graphicKey ?? '';
		FilterRenderer.runOnMainThread(() -> initialize(width, height));
	}

	function initialize(width:Int, height:Int):Void
	{
		_renderer = new Context3DRenderer(FlxG.stage.context3D);
		_renderer.__worldTransform = new Matrix();
		_renderer.__worldColorTransform = new ColorTransform();

		_bitmaps = [];
		_camera = new FlxCamera();
		_matrix = FilterRenderer.matrixPool.get();

		init(width, height);
	}

	public function draw(?parent:FlxSprite, camera:FlxCamera, matrix:FlxMatrix, ?colorTransform:ColorTransform, ?blend:BlendMode, ?smoothing:Bool,
			?shader:FlxShader, ?blendTarget:Context3DBlendTarget):Void
	{
		if (!lime.system.ThreadPool.isMainThread())
		{
			FilterRenderer.runOnMainThread(() -> draw(parent, camera, matrix, colorTransform, blend, smoothing, shader, blendTarget));
			return;
		}

		var frame:FlxFrame = graphic.imageFrame.frame;

		if (parent != null)
		{
			if (parent.clipRect != null)
			{
				if (parent.clipRect.isEmpty) // no need to render shit
					return;

				frame = frame.clipTo(parent.clipRect, _frame);
			}
		}

		_matrix.identity();
		frame.prepareMatrix(_matrix);
		_matrix.concat(matrix);

		camera.drawPixels(frame, graphic.bitmap, _matrix, colorTransform, blend, smoothing, shader, blendTarget);
	}

	public function destroy():Void
	{
		if (!lime.system.ThreadPool.isMainThread())
		{
			FilterRenderer.runOnMainThread(() -> destroy());
			return;
		}

		_renderer.__cleanup();
		_renderer = null;

		for (bitmap in _bitmaps.iterator())
		{
			if (bitmap.__texture != null)
				bitmap.__texture.dispose();
			bitmap.dispose();
		}

		_bitmaps = null;
		_currentBitmap = null;

		_camera = FlxDestroyUtil.destroy(_camera);

		FilterRenderer.matrixPool.release(_matrix);
		_matrix = null;

		graphic = FlxDestroyUtil.destroy(graphic);
	}

	/**
	 * Initializes the render texture internal data to be used for rendering.
	 * This function **MUST** be called before using ``RenderTexture.render`` if you plan on dynamically
	 * changing the size of the texture from it's initial resolution.
	 *
	 * @param width New width of the texture.
	 * @param height New height of the texture.
	 *
	 */
	public function init(width:Int, height:Int):Void
	{
		if (!lime.system.ThreadPool.isMainThread())
		{
			FilterRenderer.runOnMainThread(() -> init(width, height));
			return;
		}

		_camera.clearDrawStack();
		_camera.canvas.graphics.clear();
		#if FLX_DEBUG
		_camera.debugLayer.graphics.clear();
		#end
		_camera.width = width;
		_camera.height = height;

		_prepareTexture(width, height);
		graphic.bitmap = _currentBitmap;
		graphic.imageFrame.frame.frame.set(0, 0, width, height);
	}

	/**
	 * Provides a way to add custom draw contents onto the internal camera of the texture.
	 * Used a custom callback which supplies the ``FlxCamera`` to render to and a usable helper identity ``FlxMatrix``.
	 *
	 * @param drawCallback Custom callback with the internal ``FlxCamera`` and helper ``FlxMatrix``.
	 *
	 */
	public function drawToCamera(drawCallback:FlxCamera->FlxMatrix->Void):Void
	{
		if (!lime.system.ThreadPool.isMainThread())
		{
			FilterRenderer.runOnMainThread(() -> drawToCamera(drawCallback));
			return;
		}

		_matrix.identity();
		drawCallback(_camera, _matrix);
	}

	/**
	 * Renders the drawn contents of the internal camera onto the texture.
	 */
	public function render():Void
	{
		if (!lime.system.ThreadPool.isMainThread())
		{
			FilterRenderer.runOnMainThread(() -> render());
			return;
		}

		_camera.render();
		_camera.canvas.__update(false, true);

		_renderer.__cleanup();

		_renderer.setShader(_renderer.__defaultShader);
		_renderer.__allowSmoothing = antialiasing;
		_renderer.__pixelRatio = #if openfl_disable_hdpi 1 #else Lib.current.stage.window.scale #end;
		_renderer.__worldAlpha = 1 / _camera.canvas.__worldAlpha;
		_renderer.__worldTransform.copyFrom(_camera.canvas.__renderTransform);
		_renderer.__worldTransform.invert();
		_renderer.__worldColorTransform.__copyFrom(_camera.canvas.__worldColorTransform);
		_renderer.__worldColorTransform.__invert();
		_renderer.__setRenderTarget(_currentBitmap);

		var context = _renderer.__context3D;
		var cacheRTT = context.__state.renderToTexture;
		var cacheRTTDepthStencil = context.__state.renderToTextureDepthStencil;
		var cacheRTTAntiAlias = context.__state.renderToTextureAntiAlias;
		var cacheRTTSurfaceSelector = context.__state.renderToTextureSurfaceSelector;

		context.setRenderToTexture(_currentBitmap.getTexture(context), true);
		context.clear(0, 0, 0, 0);
		_renderer.__render(_camera.canvas);

		if (cacheRTT != null)
		{
			context.setRenderToTexture(cacheRTT, cacheRTTDepthStencil, cacheRTTAntiAlias, cacheRTTSurfaceSelector);
		}
		else
		{
			context.setRenderToBackBuffer();
		}
	}

	function _prepareTexture(width:Int, height:Int):Void
	{
		var requireTexture = _currentBitmap == null || (_currentBitmap.width != width || _currentBitmap.height != height);
		if (!requireTexture)
			return;

		final id:String = Std.string(width) + 'x' + Std.string(height);

		if (!_bitmaps.exists(id))
			_bitmaps.set(id, BitmapData.fromTexture(FlxG.stage.context3D.createRectangleTexture(width, height, BGRA, true)));

		_currentBitmap = _bitmaps.get(id);

		if (graphic == null)
    {
      if (graphicKey != '')
      {
        @:privateAccess
        graphic = new FlxGraphic(graphicKey, _currentBitmap);
      }
      else
      {
        graphic = FlxGraphic.fromBitmapData(_currentBitmap, false, null, false);
      }
    }
	}
}
